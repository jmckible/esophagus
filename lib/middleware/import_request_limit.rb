# Refuses a request to /imports whose declared length is past any page the
# model would accept, before Rails reads or parses the body. Encoding adds to
# Import::BODY_LIMIT (5 MB): a little for multipart, and for the Shortcut's
# JSON an escape on every quote, newline and (Apple's encoder) every slash,
# so this sits well above it and the model's validation stays the exact
# check. A request without a Content-Length (chunked) passes here and is
# bounded only by that validation.
class ImportRequestLimit

  LIMIT = 12 * 1024 * 1024
  # Matched against the path as the router normalises it, so //imports and
  # /imports.json, which reach the same actions, are caught too.
  PATH  = %r{\A/imports(?:[./]|\z)}

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless env['CONTENT_LENGTH'].to_i > LIMIT && PATH.match?(ActionDispatch::Journey::Router::Utils.normalize_path(env['PATH_INFO']))
    [413, { 'content-type' => 'text/plain; charset=utf-8' }, ["That page is too large to import: the limit is 5 MB.\n"]]
  end

end
