# One recipe page brought in from a URL. Holds the fetch and what the model made
# of it; the recipe it produced is a trial Recipe.
class Import < ApplicationRecord

  class Error < StandardError; end

  belongs_to :cookbook
  belongs_to :recipe, optional: true
  belongs_to :section, optional: true

  enum :source, { fetch: 'fetch', html: 'html', text: 'text' }, prefix: true
  enum :state, { pending: 'pending', failed: 'failed', done: 'done' }

end
