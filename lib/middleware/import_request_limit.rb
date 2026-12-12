# Refuses a request to /imports whose declared length is past any page the
# model would accept, before Rails reads or parses the body. Multipart and
# JSON add a little to Import::BODY_LIMIT (5 MB), so this sits above it, and
# the model's validation stays the exact check. A request without a
# Content-Length (chunked) passes here and is bounded only by that validation.
class ImportRequestLimit

  LIMIT = 8 * 1024 * 1024
  PATH  = %r{\A/imports(?:/|\z)}

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless PATH.match?(env['PATH_INFO'].to_s) && env['CONTENT_LENGTH'].to_i > LIMIT
    [413, { 'content-type' => 'text/plain; charset=utf-8' }, ["That page is too large to import: the limit is 5 MB.\n"]]
  end

end
