# Esophagus

Personal recipe management app. Rails 8.1 on Ruby 4.0, SQLite, Haml, Turbo 8 with morphing, Stimulus + importmap. Deployed with Kamal to `dell.hummingbird-ostrich.ts.net`, which is also the dev machine.

## Commands

```bash
bin/dev                  # Dev server by hand, on port 3021; pitchfork serves it at http://esophagus.localhost:8088
bin/rails test           # Model tests, plus request tests for imports and trials; thin elsewhere, so also check pages in the running app
bin/ci                   # rubocop, haml-lint and the tests, then the signoff status on HEAD
bundle exec rubocop      # Lint (config is permissive)
bundle exec haml-lint app/views
bin/deploy               # Pushes main if GitHub lacks it, then deploys with Kamal and records the GitHub deployment
bin/push-recipe 6 [12 ...] # Copy recipes' instructions from dev to production (backs up to tmp/backups)
bin/prod-read 'puts Recipe.count' # Read-only Ruby against production (query_only pragma)
kamal logs               # Production logs (alias in config/deploy.yml; follows, so pipe to head)
kamal console            # Production Rails console
```

## Dev server

pitchfork usually has the dev server running at `http://esophagus.localhost:8088`: check `/up` there before starting another. `bin/dev` by hand serves on port 3021.

Every page except `/login` and the public cookbook/recipe pages needs the encrypted `user_id` cookie. Without it you get a redirect to `/login`.

## Domain Model

**Cookbook** → **Recipe** ← **Cook** (log entry with date)
**Cookbook** → **Book** ← **Recipe** (printed source, with `book_page`)
**Cookbook** → **Section** (organizing recipes)
**Cookbook** → **User** (email/password auth)
**Cookbook** → **Import** → **Recipe** (a page fetched and rewritten into a trial recipe)

**Recipe statistics** (`app/models/recipe.rb`):
- `favorite?`: 12+ cooks
- `forgotten?`: a favorite not cooked in 45+ days that is between 2.5x and 6x its expected interval. Past 6x it ages out, on the theory that you've moved on rather than forgotten it. `not_kid_friendly` recipes are never forgotten, since dropping those was deliberate.
- `family_last_cooked_on`: max across parent + variants
- `kid_status`: string enum. `nil` means not yet assessed, which is different from `not_kid_friendly`.

**Trial recipes:** `recipes.trial` marks a recipe held for trying: no section, no parent (a check constraint, `recipes_trial_stands_alone`), listed under Trying on the index and absent from public pages. `Recipe.kept` is everything else, and is the scope for anything public or exported. `Recipe#keep(section)` and `Recipe#discard` recheck `trial?` under the row lock, so a stale tab can't delete a kept recipe.

**Recipe variants:** Self-referential `parent_id`. Base recipes have nil parent, variants point to base. Variants can't have their own variants (enforced by validation).

## Architecture

**Current context:** `Current.user` and `Current.cookbook` via `ActiveSupport::CurrentAttributes`. Controllers scope queries with `Current.cookbook.recipes.find(id)`, which serves as the authorization check, so don't query `Recipe` unscoped in authenticated controllers.

**Public pages:** `Public::` controllers, mounted at the root path (`namespace :public, path: nil`). Cookbooks are looked up by `Cookbook#param` (a slug), not by id.

**URL shortcuts:** `/r/123` is the authenticated recipe path.

**Recipe import:** `docs/plans/recipe-import.md` is the design. `Import.start(cookbook, url:, body:, source:)` queues `ImportJob`; `Import#run` fetches (`Import::Fetch`), cleans (`Import::Page`), has Claude rewrite the page into the house format (`Import::Format`), sanitizes and checks the result's shape (`Import::Markup`), and makes a trial recipe.
- **Attempts:** every write a job makes is conditional on the row still being `running` at its attempt number, so a retry or a second execution can't clobber the first. Keep that when adding a write.
- **Fetch:** `Import::Fetch` is the only way the app fetches a URL it was given (pages and photos). It refuses anything not globally routable, tailnet addresses included, and pins the resolved address. Sites behind a browser check (Serious Eats) fail with a message; they are imported by pasting the page or through the Shortcut, and the check is not to be worked around.
- **Stored bodies** are cleaned before the first write: no scripts, links, images or hidden content.
- **Claude:** `Claude.call` uses the `anthropic` gem in production (`ANTHROPIC_API_KEY`) and `claude -p` on the subscription everywhere else; `CLAUDE_VIA=api|cli` overrides.
- **Chips:** `TimingChip` is the timeline's chip grammar in Ruby. It and `timeline_controller.js` must agree on `test/fixtures/files/timing_chips.json`; change both together.
- **Shortcut:** `POST /imports` with `Authorization: Bearer <users.import_token>` and JSON `{url, body}` (`docs/import-shortcut.md`). A bearer request is token-only, honoured on that one action, and the only request that skips CSRF.
- **Eval:** `.claude/hillclimb/import/` holds the cases, checks, judge and runner; `cases.md` lists the cases and the commands are in `harness/runner.rb`. Page bodies and run output are git-ignored. Its approval gate hashes the app files that grade (`app_paths` in `_state.json`: the validator, chip grammar, page cleaner and Claude client), so a change to one needs `--approve-harness` before the next run. A run that calls a model prints its estimated cost and needs `--budget USD`: the number is Jordan's, asked for before each run and not carried to the next variant, since a judged grid costs about $40 of Fable and Opus calls and a tuning loop invites one more.

**Counter cache:** `Cook` uses `counter_cache: :cooks_count`. Never set it manually. Bulk deletes (`delete_all`) bypass callbacks and break the cache. Deleting a cook exists only to undo a misclicked recent one, so the delete control stays on the Recent row: none on history views, and no density traded for it.

**Rich text:** Recipe instructions are Action Text, edited with Lexxy. Image variants need `ruby-vips` in the Gemfile, because image_processing 2.x no longer pulls it in.

**Writing recipes:** `docs/recipe-format.md` is the format for instructions: mise-grouped ingredients, quantities in the steps, timing chips, books, photos, and pushing to production. Read it before writing or rewriting a recipe.

**Styles:** "Market day", chosen on the design canvas at https://claude.ai/artifact/Jxo261hiBXYhkLg97jjwBX (rows D, F3/F4 and H are the spec).
- **Scales:** sizes, radii and tracking come from the scale tokens in `tokens.css`, shared with dashboard and stardate.
- **Colour:** a green-tinted daylight ground, white `.panel`s with 16px radius, and ink UI, with dark mode following the device. Tomato (`--accent`) is the only accent. Section hues come from `Section.hue_class_for` (12 oklch hues, first section unmarked). Favorite is font weight, not colour.
- **Type:** Schibsted Grotesk for everything and Fragment Mono for counts and dates, self-hosted from `app/assets/fonts`. A new font file needs a server restart (`touch tmp/restart.txt`) before Propshaft fingerprints its `url()`.
- **Pages:** pages render inside `main.page` (`content_for :page_class, 'page--narrow'` for forms) and open with `page_header`. The recipe body picks a treatment from `recipe_body_kind`: structured markup (an `ol`) gets ingredients beside directions via CSS only, while prose, link-only and book recipes read as one column or a source panel.
- **Use:** the index is used mostly on a phone. The calendar is rarely used and isn't optimised. Declined along the way: photos in the index, a forgotten-favorites callout, a bottom tab bar.

## Turbo 8 Patterns

Global morphing enabled:
```haml
= turbo_refreshes_with method: :morph, scroll: :preserve
```

**Turbo Frames + Morphing conflict:** With global morphing, form submissions inside frames can append instead of replace. Return Turbo Streams from update actions:

```ruby
def update
  if @section.update(params)
    render turbo_stream: turbo_stream.replace(@section, partial: 'display', locals: { section: @section })
  else
    render turbo_stream: turbo_stream.replace(@section, partial: 'edit_form', locals: { section: @section }), status: :unprocessable_content
  end
end
```

**When to use what:**
- Turbo Streams: inline editing, row operations, removals
- Redirects with morphing: simple create/update flows
- Links that trigger actions: add `data: { turbo_prefetch: false }`, otherwise hover prefetch runs the stream

## Deployment

Production is https://es.ophag.us, served via kamal-proxy behind a Cloudflare Tunnel. SQLite lives in the `esophagus_storage` volume.

- Kamal builds from the committed HEAD, so commit before deploying. Uncommitted changes aren't included.
- `bin/docker-entrypoint` runs `db:prepare` on boot, so migrations apply on deploy.
- Pushing to GitHub does not deploy. Deploy with `bin/deploy`. A PR the line lands is deployed by the landing pass that landed it (`.cue.yml`'s `deploy:`). `bin/ci` runs rubocop, haml-lint and the tests here, and posts the `signoff` status Cue lands a PR on.
- A PR marked ready waits in Review on Jordan's Cue Home, and an Approve there merges it, once it is signed off, and deploys it within minutes. So run `bin/ci` (it ends in the signoff, the one gate) on any PR, mark it ready when it is ready to be read, and stop. Where every issue a PR closes says Lands Without review, no Approve is asked: ready and signed off, it ships. A PR merged on GitHub isn't deployed, and what is pushed to main by hand is deployed by hand.
