class ImportJob < ApplicationJob

  def perform(import, attempt)
    import.run(attempt)
  rescue StandardError
    import.fail_attempt(attempt, 'Something went wrong during the import.')
    raise
  end

end
