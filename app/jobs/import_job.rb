# Takes the id, not the record, so a row that can't be loaded fails inside
# this rescue rather than before perform.
class ImportJob < ApplicationJob

  def perform(import_id, attempt)
    Import.find_by(id: import_id)&.run(attempt)
  rescue StandardError
    Import.find_by(id: import_id)&.fail_attempt(attempt, 'Something went wrong during the import.')
    raise
  end

end
