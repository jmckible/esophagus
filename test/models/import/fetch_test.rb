require 'test_helper'

class Import::FetchTest < ActiveSupport::TestCase

  # Sends example.test to a server on loopback; every other host takes the
  # real resolver and policy, so a redirect away from it is checked as usual.
  class LocalFetch < Import::Fetch
    private

    def address_for(uri)
      uri.hostname == 'example.test' ? '127.0.0.1' : super
    end
  end

  class SlowFetch < LocalFetch
    TIMEOUT = 0.5
  end

  class QuickReadFetch < LocalFetch
    READ    = 0.15
    TIMEOUT = 0.5
  end

  # One canned response per path, served over a real socket so Net::HTTP's
  # chunking, decompression and streaming all run.
  class Server
    attr_reader :port, :requests

    def initialize(routes)
      @routes   = routes
      @requests = []
      @server   = TCPServer.new('127.0.0.1', 0)
      @port     = @server.addr[1]
      @thread   = Thread.new { loop { serve(@server.accept) } }
    end

    def close
      @thread.kill
      @server.close
    end

    def serve(socket)
      head = +''
      while (line = socket.gets) && line != "\r\n"
        head << line
      end
      @requests << head
      response = @routes.fetch(head[/\AGET (\S+)/, 1]) { Server.respond('404 Not Found') }
      response.respond_to?(:call) ? response.call(socket) : socket.write(response)
    rescue SystemCallError, IOError
    ensure
      socket.close
    end

    def self.respond(status, body = '', headers = {})
      headers = { 'Content-Length' => body.bytesize, 'Connection' => 'close' }.merge(headers)
      "HTTP/1.1 #{status}\r\n#{headers.map { "#{it[0]}: #{it[1]}\r\n" }.join}\r\n".b + body.b
    end
  end

  def serve(routes)
    @server = Server.new(routes)
  end

  def url(path) = "http://example.test:#{@server.port}#{path}"

  teardown { @server&.close }

  test 'address policy' do
    allowed = %w[93.184.215.14 8.8.8.8 1.1.1.1 2606:4700:4700::1111 2001:4860:4860::8888 ::ffff:8.8.8.8]
    refused = %w[
      127.0.0.1 127.255.255.254 10.0.0.1 172.16.0.1 172.31.255.255 192.168.1.1 100.64.0.1 100.127.255.254
      169.254.169.254 0.0.0.0 0.1.2.3 224.0.0.1 239.255.255.250 255.255.255.255 240.0.0.1
      192.0.2.1 198.51.100.1 203.0.113.1 198.18.0.1 192.0.0.8
      ::1 :: ::ffff:10.0.0.1 ::ffff:127.0.0.1 ::ffff:169.254.169.254 ::ffff:100.64.0.1 ::10.0.0.1
      fc00::1 fd7a:115c:a1e0::1 fe80::1 ff02::1 2001:db8::1 2001::1 2002:a00:1::1 64:ff9b::a00:1 3fff::1
    ]
    allowed.each { assert Import::Fetch.allowed?(it), "#{it} should be allowed" }
    refused.each { assert_not Import::Fetch.allowed?(it), "#{it} should be refused" }
    assert_not Import::Fetch.allowed?('not an address')
  end

  test 'refuses non-public hosts through the real resolver' do
    ['http://127.0.0.1:3031/', 'http://[::ffff:10.0.0.1]/', 'http://169.254.169.254/latest/meta-data/', 'http://100.64.0.1/', 'http://[fc00::1]/', 'http://localhost/'].each do |address|
      error = assert_raises(Import::Error) { Import::Fetch.call(address) }
      assert_match(/isn't on the public internet/, error.message)
    end
  end

  test 'url validation' do
    assert_equal 'example.com', Import::Fetch.uri(' https://example.com/soup ').host
    assert_equal 'http', Import::Fetch.uri('http://example.com').scheme
    ['ftp://example.com/x', 'javascript:alert(1)', '/recipes/1', 'example.com/soup', 'https://', 'http://exa mple.com', ''].each do |bad|
      assert_raises(Import::Error, bad) { Import::Fetch.uri(bad) }
    end
    error = assert_raises(Import::Error) { Import::Fetch.uri('https://user:secret@example.com/') }
    assert_match(/username or password/, error.message)
  end

  test 'fetches a page with browser headers' do
    serve('/soup' => Server.respond('200 OK', '<p>soup</p>', 'Content-Type' => 'text/html; charset=utf-8'))
    body, final_url = LocalFetch.call(url('/soup'))
    assert_equal '<p>soup</p>', body
    assert_equal url('/soup'), final_url
    request = @server.requests.first
    assert_match(/^User-Agent: Mozilla\/5\.0 .*Chrome/, request)
    assert_match(%r{^Accept: text/html}, request)
    assert_match(/^Accept-Language: en-US/, request)
  end

  test 'follows relative and absolute redirects to the final url' do
    serve(
      '/a' => Server.respond('301 Moved Permanently', '', 'Location' => '/b'),
      '/b' => ->(socket) { socket.write(Server.respond('302 Found', '', 'Location' => url('/c?x=1'))) },
      '/c?x=1' => Server.respond('200 OK', 'done', 'Content-Type' => 'text/html')
    )
    body, final_url = LocalFetch.call(url('/a'))
    assert_equal 'done', body
    assert_equal url('/c?x=1'), final_url
  end

  test 'allows five redirects and refuses a sixth' do
    routes = (0..5).to_h { ["/r#{it}", Server.respond('307 Temporary Redirect', '', 'Location' => "/r#{it + 1}")] }
    serve(routes.merge('/r6' => Server.respond('200 OK', 'end'), '/r5' => Server.respond('200 OK', 'five')))
    assert_equal 'five', LocalFetch.call(url('/r0')).first

    serve(routes.merge('/r6' => Server.respond('200 OK', 'six')))
    error = assert_raises(Import::Error) { LocalFetch.call(url('/r0')) }
    assert_match(/redirected too many times/, error.message)
  end

  test 'checks the policy on every hop' do
    serve('/a' => Server.respond('302 Found', '', 'Location' => 'http://10.0.0.1/admin'))
    error = assert_raises(Import::Error) { LocalFetch.call(url('/a')) }
    assert_match(/10\.0\.0\.1 isn't on the public internet/, error.message)
  end

  test 'a redirect to another scheme is refused' do
    serve('/a' => Server.respond('302 Found', '', 'Location' => 'file:///etc/passwd'))
    assert_raises(Import::Error) { LocalFetch.call(url('/a')) }
  end

  test 'stops reading past the byte limit' do
    serve('/big' => Server.respond('200 OK', 'x' * 2_000), '/big-error' => Server.respond('500 Internal Server Error', 'x' * 2_000))
    error = assert_raises(Import::Error) { LocalFetch.call(url('/big'), limit: 1_000) }
    assert_equal 'The page is larger than 1000 Bytes.', error.message
    assert_raises(Import::Error) { LocalFetch.call(url('/big-error'), limit: 1_000) }
    assert_equal 'x' * 2_000, LocalFetch.call(url('/big'), limit: 2_000).first
  end

  test 'the limit applies to the decompressed body' do
    gzipped = ActiveSupport::Gzip.compress('y' * 50_000)
    serve('/gz' => Server.respond('200 OK', gzipped, 'Content-Encoding' => 'gzip', 'Content-Type' => 'text/html'))
    assert_equal 'y' * 50_000, LocalFetch.call(url('/gz')).first
    assert_raises(Import::Error) { LocalFetch.call(url('/gz'), limit: 10_000) }
  end

  test 'a non-2xx is an error fit to show' do
    serve('/gone' => Server.respond('404 Not Found', 'nope'), '/blocked' => Server.respond('403 Forbidden', 'challenge'))
    assert_equal 'example.test answered 404 Not Found.', assert_raises(Import::Error) { LocalFetch.call(url('/gone')) }.message
    assert_equal 'example.test answered 403 Forbidden.', assert_raises(Import::Error) { LocalFetch.call(url('/blocked')) }.message
  end

  test 'a Cloudflare challenge says so' do
    serve('/challenge' => Server.respond('403 Forbidden', '<title>Just a moment</title>', 'cf-mitigated' => 'challenge'))
    assert_equal 'example.test wants a browser check before it shows the page.', assert_raises(Import::Error) { LocalFetch.call(url('/challenge')) }.message
  end

  test 'charset from the header' do
    serve('/latin' => Server.respond('200 OK', "<p>caf\xE9</p>".b, 'Content-Type' => 'text/html; charset=ISO-8859-1'))
    body, = LocalFetch.call(url('/latin'))
    assert_equal Encoding::UTF_8, body.encoding
    assert_equal '<p>café</p>', body
  end

  test 'charset from the meta tag when the header has none' do
    html = "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=windows-1252\"></head><body>\x93quoted\x94</body></html>".b
    serve('/meta' => Server.respond('200 OK', html, 'Content-Type' => 'text/html'))
    assert_includes LocalFetch.call(url('/meta')).first, '“quoted”'
  end

  test 'utf-8 by default, with invalid bytes dropped' do
    serve('/bad' => Server.respond('200 OK', "ok \xC3\xA9 \xFF\xFE end".b, 'Content-Type' => 'text/html'))
    body, = LocalFetch.call(url('/bad'))
    assert body.valid_encoding?
    assert_equal 'ok é  end', body
  end

  test 'an unknown charset falls back to utf-8' do
    serve('/odd' => Server.respond('200 OK', 'plain é', 'Content-Type' => 'text/html; charset=x-made-up'))
    assert_equal 'plain é', LocalFetch.call(url('/odd')).first
  end

  test 'get returns binary bodies untouched with their content type' do
    png = "\x89PNG\r\n\x1A\n\x00\xFF".b
    serve('/photo.png' => Server.respond('200 OK', png, 'Content-Type' => 'image/PNG'))
    response = LocalFetch.get(url('/photo.png'), limit: 10.megabytes)
    assert_equal png, response.body
    assert_equal Encoding::BINARY, response.body.encoding
    assert_equal 'image/png', response.content_type
    assert_equal url('/photo.png'), response.final_url
  end

  test 'the deadline covers the whole fetch, not each read' do
    drip = lambda do |socket|
      socket.write("HTTP/1.1 200 OK\r\nContent-Length: 100\r\nConnection: close\r\n\r\n")
      20.times do
        socket.write('z')
        socket.flush
        sleep 0.1
      end
    end
    serve('/drip' => drip)
    error = assert_raises(Import::Error) { SlowFetch.call(url('/drip')) }
    assert_equal 'The page took too long to load.', error.message
  end

  test 'the deadline holds against a server that drips its headers' do
    drip = lambda do |socket|
      "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nX-Slow: #{'s' * 40}\r\nContent-Length: 2\r\n".each_char do |char|
        socket.write(char)
        socket.flush
        sleep 0.02
      end
      socket.write("\r\nok")
    end
    serve('/headers' => drip)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    error = assert_raises(Import::Error) { SlowFetch.call(url('/headers')) }
    assert_equal 'The page took too long to load.', error.message
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1.0
  end

  test 'data after the end of a gzip stream is refused, and counts against the limit' do
    trailing = ActiveSupport::Gzip.compress('small') + ('z' * 3_000)
    serve('/trailing' => Server.respond('200 OK', trailing, 'Content-Encoding' => 'gzip', 'Content-Type' => 'text/html'))
    assert_equal 'The page is larger than 2 KB.', assert_raises(Import::Error) { LocalFetch.call(url('/trailing'), limit: 2.kilobytes) }.message
    assert_equal 'example.test sent data after the end of the compressed page.', assert_raises(Import::Error) { LocalFetch.call(url('/trailing')) }.message
  end

  test 'decompresses gzip and deflate itself' do
    serve(
      '/gzip' => Server.respond('200 OK', ActiveSupport::Gzip.compress('from gzip'), 'Content-Encoding' => 'gzip'),
      '/deflate' => Server.respond('200 OK', Zlib::Deflate.deflate('from deflate'), 'Content-Encoding' => 'deflate'),
      '/brotli' => Server.respond('200 OK', 'opaque', 'Content-Encoding' => 'br'),
      '/cut' => Server.respond('200 OK', ActiveSupport::Gzip.compress('x' * 1_000).byteslice(0, 20), 'Content-Encoding' => 'gzip')
    )
    assert_equal 'from gzip', LocalFetch.call(url('/gzip')).first
    assert_equal 'from deflate', LocalFetch.call(url('/deflate')).first
    assert_match(/^Accept-Encoding: gzip, deflate\r$/, @server.requests.first)
    assert_raises(Import::Error) { LocalFetch.call(url('/brotli')) }
    assert_raises(Import::Error) { LocalFetch.call(url('/cut')) }
  end

  test 'a body shorter than its Content-Length is an error' do
    serve('/short' => Server.respond('200 OK', 'only ten b', 'Content-Length' => 100))
    error = assert_raises(Import::Error) { LocalFetch.call(url('/short')) }
    assert_equal 'The page from example.test ended before it finished.', error.message
  end

  test 'a redirect or error body is not read' do
    serve('/moved' => Server.respond('301 Moved Permanently', 'x' * 5_000, 'Location' => '/here'), '/here' => Server.respond('200 OK', 'here'))
    assert_equal 'here', LocalFetch.call(url('/moved'), limit: 1_000).first
  end

  test 'charset labels: quoted, any case, pseudo-encodings and malformed headers' do
    half = "<p>\xBD cup</p>".b
    serve(
      '/quoted' => Server.respond('200 OK', half, 'Content-Type' => 'text/html; charset="windows-1252"'),
      '/upper' => Server.respond('200 OK', half, 'Content-Type' => 'TEXT/HTML; CHARSET=windows-1252'),
      '/internal' => Server.respond('200 OK', 'plain é', 'Content-Type' => 'text/html; charset=internal'),
      '/malformed' => Server.respond('200 OK', 'plain é', 'Content-Type' => 'text/html; foo'),
      '/fallback' => Server.respond('200 OK', "<meta charset=\"windows-1252\"><p>\xBD cup</p>".b, 'Content-Type' => 'text/html; charset=utf-16')
    )
    assert_equal '<p>½ cup</p>', LocalFetch.call(url('/quoted')).first
    assert_equal '<p>½ cup</p>', LocalFetch.call(url('/upper')).first
    assert_equal 'text/html', LocalFetch.get(url('/upper')).content_type
    assert_equal 'plain é', LocalFetch.call(url('/internal')).first
    assert_equal 'plain é', LocalFetch.call(url('/malformed')).first
    assert_includes LocalFetch.call(url('/fallback')).first, '½ cup'
  end

  test 'charset comes only from real declarations, and never a binary label' do
    half = '<p>½ cup</p>'
    serve(
      '/data-attr' => Server.respond('200 OK', %(<meta name="x" data-charset="windows-1252">#{half}), 'Content-Type' => 'text/html'),
      '/meta-attr' => Server.respond('200 OK', %(<meta name="x" data-charset="windows-1252"><meta charset="utf-8">#{half}), 'Content-Type' => 'text/html'),
      '/binary' => Server.respond('200 OK', half, 'Content-Type' => 'text/html; charset=binary'),
      '/ascii-8bit' => Server.respond('200 OK', half, 'Content-Type' => 'text/html; charset=ASCII-8BIT'),
      '/in-quotes' => Server.respond('200 OK', half, 'Content-Type' => 'text/html; profile="a; charset=windows-1252; b"'),
      '/escaped' => Server.respond('200 OK', "<p>\xBD cup</p>".b, 'Content-Type' => 'text/html; profile="a\\"; charset=x"; charset=windows-1252'),
      '/http-equiv' => Server.respond('200 OK', %(<meta content="text/html; charset=windows-1252" http-equiv="Content-Type"><p>\xBD cup</p>).b, 'Content-Type' => 'text/html'),
      '/next-meta' => Server.respond('200 OK', %(<meta charset="binary"><meta charset="windows-1252"><p>\xBD cup</p>).b, 'Content-Type' => 'text/html')
    )
    %w[/data-attr /meta-attr /binary /ascii-8bit /in-quotes /escaped /http-equiv /next-meta].each do |path|
      body = LocalFetch.call(url(path)).first
      assert_includes body, '<p>½ cup</p>', path
      assert_not_includes body, 'Â', path
    end
  end

  test 'a deadline that lands mid-chunk is overrun by at most two reads' do
    drip = lambda do |socket|
      socket.write("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n1000\r\n")
      5.times do
        socket.write('a')
        socket.flush
        sleep 0.1
      end
      sleep 3
    end
    serve('/stall' => drip)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_raises(Import::Error) { QuickReadFetch.call(url('/stall')) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, QuickReadFetch::TIMEOUT + (2 * QuickReadFetch::READ)
  end

  test 'a commented-out or scripted meta charset is skipped' do
    serve(
      '/commented' => Server.respond('200 OK', '<!-- <meta charset="windows-1252"> --><meta charset="utf-8"><p>½ café</p>', 'Content-Type' => 'text/html'),
      '/unclosed' => Server.respond('200 OK', '<!-- <meta charset="windows-1252"><p>½ café</p>', 'Content-Type' => 'text/html'),
      '/scripted' => Server.respond('200 OK', %(<script>document.write('<meta charset="windows-1252">')</script><style>/* <meta charset="windows-1252"> */</style><p>½ café</p>), 'Content-Type' => 'text/html'),
      '/real' => Server.respond('200 OK', %(<!-- note --><meta charset="windows-1252"><p>\xBD caf\xE9</p>).b, 'Content-Type' => 'text/html')
    )
    %w[/commented /unclosed /scripted /real].each do |path|
      body = LocalFetch.call(url(path)).first
      assert_includes body, '<p>½ café</p>', path
      assert_not_includes body, 'Â', path
    end
  end

  test 'ports outside 1 to 65535 are refused, on redirects too' do
    ['http://8.8.8.8:65537/', 'http://8.8.8.8:0/', 'http://8.8.8.8:99999999999999999999/'].each do |bad|
      error = assert_raises(Import::Error, bad) { Import::Fetch.call(bad) }
      assert_equal "That link's port number isn't valid.", error.message
    end
    serve('/a' => Server.respond('302 Found', '', 'Location' => 'http://example.test:70000/'))
    assert_raises(Import::Error) { LocalFetch.call(url('/a')) }
  end

  test 'a refused connection is an error fit to show' do
    port = TCPServer.new('127.0.0.1', 0).then { |server| server.addr[1].tap { server.close } }
    error = assert_raises(Import::Error) { LocalFetch.call("http://example.test:#{port}/") }
    assert_equal "Couldn't connect to example.test.", error.message
  end

end
