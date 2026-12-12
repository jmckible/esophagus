# One recipe page brought in from a URL. Holds the fetch and what the model made
# of it; the recipe it produced is a trial Recipe.
#
# Every attempt has a number. A job claims its attempt by moving the row from
# pending to running, and writes only while the row is still running at that
# attempt: a stalled import that is retried can't produce two recipes, two
# executions of one attempt can't mix their pages, and a late failure can't
# overwrite a success.
class Import < ApplicationRecord

  BODY_LIMIT = 5.megabytes

  class Error < StandardError; end

  # Longer than any attempt can live: a 20s fetch and a Claude call of at most
  # 5 minutes through the CLI, or two of 3 through the API.
  STALL = 10.minutes

  # The page text the model reads, until the eval picks.
  VARIANT = :page

  belongs_to :cookbook
  belongs_to :recipe, optional: true
  belongs_to :section, optional: true

  enum :source, { fetch: 'fetch', html: 'html', text: 'text' }, prefix: true
  enum :state, { pending: 'pending', running: 'running', failed: 'failed', done: 'done' }

  # Failed, or stalled: never an attempt a job may still finish.
  scope :removable, ->{ where(state: 'failed').or(where(state: %w[pending running], updated_at: ...STALL.ago)) }
  scope :unfinished, ->{ where.not(state: 'done') }

  # Finds or creates the import for a URL and returns it, with errors when it
  # couldn't be saved or its page couldn't be cleaned. A supplied body
  # replaces a failed or stalled attempt's.
  def self.start(cookbook, url:, body: nil, source: nil)
    import = cookbook.imports.find_or_initialize_by(url: url.to_s.strip)
    if import.new_record?
      source = body.present? ? source || 'text' : 'fetch'
      import.source = source
      import.body = supplied_body(body, source:, url: import.url) if body.present?
      import.enqueue if import.save
    elsif body.present?
      import.restart(body:, source:)
    end
    import
  rescue Error => e
    import.errors.add(:base, e.message)
    import
  rescue ActiveRecord::RecordNotUnique
    cookbook.imports.find_by!(url: url.to_s.strip)
  end

  # A page from a browser is cleaned before its first write, since the whole
  # document carries account details. One over the limit stays as it is, for
  # the validation to refuse before anything is written. Raises Error when
  # the page can't be read.
  def self.supplied_body(body, source:, url:)
    return body unless source.to_s == 'html' && body.bytesize <= BODY_LIMIT
    Page.new(body, url:, source: 'html').html
  end

  # A job that can't be queued would leave the row pending with nothing to
  # run it, so the attempt fails instead.
  def enqueue
    job = ImportJob.perform_later(id, attempt)
    raise Error, 'the job was not enqueued' unless job&.successfully_enqueued?
  rescue StandardError => e
    Rails.logger.error("Import #{id}: couldn't enqueue attempt #{attempt}: #{e.class}")
    fail_attempt(attempt, "The import couldn't start. Try again.")
  end

  # Ends the attempt as failed, unless another attempt or a success has
  # already taken the row.
  def fail_attempt(attempt, message, **usage)
    transition(attempt, from: %w[pending running], state: 'failed', error: message.to_s.truncate(500), **usage)
  end

  # Deletes the import if it failed or stalled, in one statement so a job
  # finishing meanwhile can't be orphaned. False when it had moved on.
  def remove
    Import.removable.where(id:).delete_all == 1
  end

  # Begins a new attempt and enqueues it, from failed or stalled only. Decided
  # under the lock, after the reload, so a stale request can't act on a body
  # another one just supplied. refetch drops a fetched body, since a cached
  # captcha never gets better; a body replaces whatever was there, along with
  # the address a fetch was redirected to, which was the page it replaces.
  # A body that can't be cleaned leaves the import as it was, with the error.
  def restart(body: nil, source: nil, refetch: false)
    restarted = with_lock do
      next false unless failed? || stalled?

      attributes = { state: 'pending', error: nil, attempt: attempt + 1 }
      if body.present?
        source ||= 'text'
        attributes.merge!(body: Import.supplied_body(body, source:, url:), source:, final_url: nil)
      elsif refetch && source_fetch?
        attributes.merge!(body: nil, final_url: nil)
      end
      next true if update(attributes)
      # Back to the state the page shows, keeping the errors
      restore_attributes
      false
    end
    enqueue if restarted
    restarted
  rescue Error => e
    errors.add(:base, e.message)
    false
  end

  # Runs one attempt. Taking it from pending to running is the first write, so
  # a second execution of the same attempt finds it running and leaves.
  def run(attempt)
    return unless transition(attempt, from: 'pending', state: 'running')
    reload

    page_body, page_url = body.present? ? [body, final_url] : Fetch.call(url)
    page = Page.new(page_body, url: page_url || url, source:)
    html = page.html
    raise Error, too_large if html.bytesize > BODY_LIMIT
    # Stored before the call, so a failed format keeps the page it read.
    return unless transition(attempt, from: 'running', body: html, final_url: page_url)

    result = Format.call(page, cookbook:, variant: VARIANT)
    usage  = { model: result.model, input_tokens: result.input_tokens, output_tokens: result.output_tokens }
    return fail_attempt(attempt, result.problem, **usage) unless result.ok?

    recipe = complete(attempt, result, usage) or return
    attach_photo(recipe, page.image_url)
  rescue Error, Claude::Error, ActiveRecord::RecordInvalid => e
    fail_attempt(attempt, e.message)
  end

  def stalled?
    working? && updated_at < STALL.ago
  end

  def working?
    pending? || running?
  end

  private

  # Only if the recipe still has no photo: one the cook attached meanwhile wins.
  def attach_photo(recipe, url)
    recipe.attach_photo_from(url, replace: false) if url
  rescue StandardError => e
    Rails.logger.warn("Import #{id}: no photo from #{url.to_s[%r{\A\w+://([^/:?#]+)}, 1]}: #{e.class}")
  end

  # Creates the recipe under the row lock, after checking the attempt still
  # owns the row. Returns the recipe, or nil when it didn't.
  def complete(attempt, result, usage)
    with_lock do
      next unless running? && self.attempt == attempt
      recipe = cookbook.recipes.create!(name: result.name, instructions: result.instructions, link: final_url || url, trial: true)
      update!(state: 'done', error: nil, recipe:, section: result.section, adjustments: result.changes,
        source_ingredients: result.source_ingredients, **usage)
      recipe
    end
  end

  def too_large
    "The page is larger than #{ActiveSupport::NumberHelper.number_to_human_size(BODY_LIMIT)}."
  end

  # Writes only while the row is in one of the states at this attempt, in
  # one statement. A write that lands is copied to this object, which a
  # reload would do too but would forget that the import was just created.
  def transition(attempt, from:, **attributes)
    attributes[:updated_at] = Time.current
    return false unless Import.where(id:, state: from, attempt:).update_all(attributes) == 1
    assign_attributes(attributes)
    clear_attribute_changes(attributes.keys)
    true
  end

  validate :body_within_limit
  validate :url_is_a_web_address

  def body_within_limit
    errors.add(:base, too_large) if body.to_s.bytesize > BODY_LIMIT
  end

  def url_is_a_web_address
    Fetch.uri(url)
  rescue Error => e
    errors.add(:base, e.message)
  end

end
