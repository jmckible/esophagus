# Run using bin/ci

CI.run do
  step "Setup", "bundle check || bundle install"
  step "Style: Ruby", "bin/rubocop"
  step "Style: Haml", "bundle exec haml-lint app/views"
  step "Tests: Rails", "bin/rails test"

  # The signoff status Cue lands a PR on. Requires `gh extension install basecamp/gh-signoff`.
  if success?
    step "Signoff: All systems go. Ready for merge and deploy.", "gh signoff"
  else
    failure "Signoff: CI failed. Do not merge or deploy.", "Fix the issues and try again."
  end
end
