# One recipe page brought in from a URL. Holds the fetch and what the model made
# of it; the recipe it produced is a trial Recipe.
#
# Every attempt has a number, and a job writes only while the row is still
# pending at its attempt: a stalled import that is retried can't produce two
# recipes, and a late failure can't overwrite a success.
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
  enum :state, { pending: 'pending', failed: 'failed', done: 'done' }

  scope :unfinished, ->{ where.not(state: 'done') }

  # Finds or creates the import for a URL and returns it, with errors when it
  # couldn't be saved. A supplied body replaces a failed attempt's.
  def self.start(cookbook, url:, body: nil, source: nil)
    import = cookbook.imports.find_or_initialize_by(url: url.to_s.strip)
    if import.new_record?
      import.assign_attributes(body: body.presence, source: body.present? ? source || 'text' : 'fetch')
      import.enqueue if import.save
    elsif import.failed? && body.present?
      import.restart(body:, source:)
    end
    import
  rescue ActiveRecord::RecordNotUnique
    cookbook.imports.find_by!(url: url.to_s.strip)
  end

  def enqueue
    ImportJob.perform_later(self, attempt)
  end

  # Ends the attempt as failed, unless another attempt or a success has
  # already taken the row.
  def fail_attempt(attempt, message, **usage)
    claim(attempt, state: 'failed', error: message.to_s.truncate(500), **usage)
  end

  # Begins a new attempt and enqueues it. refetch drops a fetched body, since
  # a cached captcha never gets better; a body replaces whatever was there.
  def restart(body: nil, source: nil, refetch: false)
    attributes = { state: 'pending', error: nil }
    if body.present?
      attributes.merge!(body:, source: source || 'text')
    elsif refetch && source_fetch?
      attributes.merge!(body: nil, final_url: nil)
    end

    restarted = with_lock do
      next false if done?
      next true if update(attributes.merge(attempt: attempt + 1))
      # Back to the failed state the page shows, keeping the errors
      restore_attributes
      false
    end
    enqueue if restarted
    restarted
  end

  def run(attempt)
    return unless owns?(attempt)

    page_body, page_url = body.present? ? [body, final_url] : Fetch.call(url)
    page = Page.new(page_body, url: page_url || url, source:)
    # Stored before the call, so a failed format keeps the page it read.
    return unless claim(attempt, body: page.html, final_url: page_url)

    result = Format.call(page, cookbook:, variant: VARIANT)
    usage  = { model: result.model, input_tokens: result.input_tokens, output_tokens: result.output_tokens }
    return fail_attempt(attempt, result.problem, **usage) unless result.ok?

    recipe = complete(attempt, result, usage) or return
    attach_photo(recipe, page.image_url)
  rescue Error, Claude::Error, ActiveRecord::RecordInvalid => e
    fail_attempt(attempt, e.message)
  end

  def stalled?
    pending? && updated_at < STALL.ago
  end

  private

  def attach_photo(recipe, url)
    recipe.attach_photo_from(url) if url
  rescue StandardError => e
    Rails.logger.warn("Import #{id}: no photo from #{url}: #{e.class}: #{e.message}")
  end

  # Writes only while the row is pending at this attempt, in one statement.
  def claim(attempt, **attributes)
    Import.where(id:, state: 'pending', attempt:).update_all(attributes.merge(updated_at: Time.current)) == 1
  end

  # Creates the recipe under the row lock, after checking the attempt still
  # owns the row. Returns the recipe, or nil when it didn't.
  def complete(attempt, result, usage)
    with_lock do
      next unless owns?(attempt)
      recipe = cookbook.recipes.create!(name: result.name, instructions: result.instructions, link: final_url || url, trial: true)
      update!(state: 'done', error: nil, recipe:, section: result.section, adjustments: result.changes,
        source_ingredients: result.source_ingredients, **usage)
      recipe
    end
  end

  def owns?(attempt)
    pending? && self.attempt == attempt
  end

  validate :body_within_limit
  validate :url_is_a_web_address

  def body_within_limit
    errors.add(:base, "The page is larger than #{ActiveSupport::NumberHelper.number_to_human_size(BODY_LIMIT)}.") if body.to_s.bytesize > BODY_LIMIT
  end

  def url_is_a_web_address
    Fetch.uri(url)
  rescue Error => e
    errors.add(:base, e.message)
  end

end
