# The only code that makes outbound requests: pages through .call, photos
# through .get. Every hop is checked against the destination policy and then
# connected to by the address that was checked, so a second DNS answer can't
# slip in between the check and the connection.
class Import::Fetch

  ACCEPT     = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8'
  ENCODINGS  = 'gzip, deflate'
  LANGUAGE   = 'en-US,en;q=0.9'
  LIMIT      = 5.megabytes
  PSEUDO     = %w[external filesystem internal locale].freeze
  READ       = 5
  REDIRECTED = [Net::HTTPMovedPermanently, Net::HTTPFound, Net::HTTPSeeOther, Net::HTTPTemporaryRedirect, Net::HTTPPermanentRedirect].freeze
  REDIRECTS  = 5

  # Not globally routable. An IPv6 address must also fall inside UNICAST,
  # which rules out loopback, unique-local, link-local, multicast and the
  # IPv4-compatible and NAT64 forms.
  REFUSED = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
    192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15
    198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
    2001::/23 2001:db8::/32 2002::/16 3fff::/20
  ].map { IPAddr.new(it) }.freeze

  # body is the bytes as fetched, decompressed; charset is the header's
  # label, if it gave one.
  Response = Data.define(:body, :charset, :content_type, :final_url) do
    def text = Import::Fetch.transcode(body, charset)
  end

  TIMEOUT    = 20
  UNICAST    = IPAddr.new('2000::/3')
  USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36'

  def self.allowed?(address)
    ip = native(IPAddr.new(address.to_s))
    return false unless ip.ipv4? || UNICAST.include?(ip)
    REFUSED.none? { it.family == ip.family && it.include?(ip) }
  rescue IPAddr::Error
    false
  end

  # [body, final_url], the body as valid UTF-8.
  def self.call(url, limit: LIMIT)
    response = get(url, limit:)
    [response.text, response.final_url]
  end

  # The header's label, else each meta declaration in turn, else UTF-8,
  # skipping any label Ruby can't transcode text from.
  def self.encoding_for(charset, body)
    [charset, *meta_charsets(body)].each do |label|
      encoding = encoding_named(label) and return encoding
    end
    Encoding::UTF_8
  end

  def self.encoding_named(label)
    label = label.to_s.strip
    return if label.empty? || PSEUDO.include?(label.downcase)
    encoding = Encoding.find(label)
    return if encoding.nil? || encoding.dummy? || encoding == Encoding::BINARY
    # Browsers read the Latin-1 and ASCII labels as Windows-1252, and pages rely on it.
    [Encoding::ISO_8859_1, Encoding::US_ASCII].include?(encoding) ? Encoding::Windows_1252 : encoding
  rescue ArgumentError
    nil
  end

  # A Response with the body's bytes untouched, whatever the content type.
  def self.get(url, limit: LIMIT)
    new(limit).get(url)
  end

  # Labels from <meta charset> and <meta http-equiv="content-type" content>,
  # in document order, from the first 4 KB, skipping comments and script and
  # style text as a browser's prescan does.
  def self.meta_charsets(body)
    head = body.byteslice(0, 4096).to_s.b
    head = head.gsub(/<!--.*?(?:-->|\z)/m, '').gsub(%r{<(script|style)\b[^>]*>.*?(?:</\1\s*>|\z)}im, '')
    head.scan(/<meta\b[^>]*>/i).filter_map do |tag|
      attributes = tag.scan(/([^\s"'=<>\/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/).to_h { |name, *values| [name.downcase, values.compact.first] }
      attributes['charset'] || (parameters(attributes['content'])['charset'] if attributes['http-equiv'].to_s.casecmp?('content-type'))
    end
  end

  def self.native(ip)
    ip.ipv6? && ip.ipv4_mapped? ? ip.native : ip
  end

  # The parameters of a header value such as Content-Type, names downcased,
  # quoted values unquoted. A quoted value is consumed whole, so a charset=
  # inside it isn't mistaken for the real one; the first of a name wins.
  def self.parameters(value)
    value.to_s.sub(/\A[^;]*/, '').scan(/;\s*([^=;\s]+)\s*=\s*("(?:[^"\\]|\\.)*"|[^;]*)/).each_with_object({}) do |(name, raw), found|
      raw = raw.strip
      raw = raw[1...-1].gsub(/\\(.)/, '\\1') if raw.size > 1 && raw.start_with?('"') && raw.end_with?('"')
      found[name.downcase] ||= raw
    end
  end

  def self.transcode(body, charset)
    body.dup.force_encoding(encoding_for(charset, body)).encode('UTF-8', invalid: :replace, undef: :replace, replace: '').scrub('')
  rescue EncodingError
    body.dup.force_encoding('UTF-8').scrub('')
  end

  # Absolute http(s) with a host, a real port and no userinfo. Returns the URI.
  def self.uri(url)
    uri = URI.parse(url.to_s.strip)
    raise Import::Error, "That isn't a web address." unless uri.is_a?(URI::HTTP) && uri.host.present?
    raise Import::Error, "Links with a username or password in them can't be imported." if uri.userinfo
    raise Import::Error, "That link's port number isn't valid." unless (1..65_535).cover?(uri.port)
    uri
  rescue URI::InvalidURIError
    raise Import::Error, "That isn't a web address."
  end

  def initialize(limit)
    @limit = limit
  end

  # Timeout bounds the whole fetch, every hop and the time between bytes
  # included; the per-operation timeouts below only end a stall sooner. An
  # expiry unwinds through Net::HTTP#start, which closes the socket.
  #
  # The real bound is TIMEOUT + 2 × READ, not TIMEOUT: when the deadline
  # lands mid-chunk, Net::HTTPResponse#read_chunked reads the chunk's CRLF in
  # an ensure, and those two bytes can arrive in two reads, each waiting up
  # to the read timeout last set, which is never more than READ.
  # One gap remains: if the deadline lands inside the TLS handshake,
  # Net::HTTP#connect's rescue doesn't see Timeout's internal exception and
  # the half-open socket, held only in a local there, is left for the
  # garbage collector to close.
  def get(url)
    @deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + self.class::TIMEOUT
    Timeout.timeout(self.class::TIMEOUT) do
      uri = self.class.uri(url)
      (REDIRECTS + 1).times do
        response = request(uri)
        return response if response.is_a?(Response)
        uri = response
      end
      raise Import::Error, "#{uri.host} redirected too many times."
    end
  rescue Timeout::Error
    raise Import::Error, 'The page took too long to load.'
  end

  private

  def address_for(uri)
    addresses = resolve(uri.hostname, uri.port).map { self.class.native(IPAddr.new(it)) }
    raise Import::Error, "#{uri.host} isn't on the public internet." unless addresses.all? { self.class.allowed?(it) }
    addresses.min_by { it.ipv4? ? 0 : 1 }.to_s
  end

  # [mime type, charset label]. A malformed header gives what it can.
  def content_type(header)
    [header.to_s.split(';').first.to_s.strip.downcase, self.class.parameters(header)['charset'].presence]
  end

  # Net::HTTP's own decompression is off: its inflater buffers input it
  # doesn't count, so trailing bytes after a gzip stream would slip past the
  # limit. Both the bytes off the wire and the bytes inflated are capped.
  def inflater_for(uri, encoding)
    case encoding.to_s.strip.downcase
    when '', 'identity' then nil
    when 'gzip', 'x-gzip', 'deflate' then Zlib::Inflate.new(Zlib::MAX_WBITS + 32)
    else raise Import::Error, "#{uri.host} sent the page in a compression that can't be read."
    end
  end

  def read(http, uri, response)
    inflater = inflater_for(uri, response['Content-Encoding'])
    wire = 0
    body = +''.b
    append = ->(bytes) { body << bytes; too_large! if body.bytesize > @limit }
    response.read_body do |chunk|
      http.read_timeout = read_timeout
      wire += chunk.bytesize
      too_large! if wire > @limit
      if inflater.nil?
        append.call(chunk)
      elsif inflater.finished?
        trailing!(uri)
      else
        inflater.inflate(chunk) { append.call(it) }
        trailing!(uri) if inflater.finished? && inflater.total_in < wire
      end
    end
    raise Import::Error, "The page from #{uri.host} ended before it finished." if inflater && !inflater.finished?
    body
  rescue Zlib::Error
    raise Import::Error, "#{uri.host} sent a page that couldn't be decompressed."
  ensure
    inflater&.close
  end

  def read_timeout = [self.class::READ, remaining].min

  def redirect_target(uri, response)
    location = response['Location'].presence or raise Import::Error, "#{uri.host} redirected without saying where."
    self.class.uri(URI.join(uri.to_s, location.strip).to_s)
  rescue URI::Error
    raise Import::Error, "#{uri.host} redirected to an address that doesn't work."
  end

  def remaining
    left = @deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
    raise Import::Error, 'The page took too long to load.' unless left.positive?
    left
  end

  # A Response, or the URI a redirect points to. A redirect or an error
  # returns before its body is read, and Net::HTTP#start closes the socket.
  def request(uri)
    http = Net::HTTP.new(uri.hostname, uri.port, nil)
    http.ipaddr        = address_for(uri)
    http.use_ssl       = uri.scheme == 'https'
    http.max_retries   = 0
    http.ignore_eof    = false
    http.open_timeout  = remaining
    http.read_timeout  = read_timeout
    http.write_timeout = remaining

    http.start do
      http.request(request_for(uri)) do |response|
        case response
        when Net::HTTPSuccess
          mime, charset = content_type(response['Content-Type'])
          return Response.new(body: read(http, uri, response), charset:, content_type: mime, final_url: uri.to_s)
        when *REDIRECTED
          return redirect_target(uri, response)
        else
          raise Import::Error, "#{uri.host} wants a browser check before it shows the page." if response['cf-mitigated'] == 'challenge'
          raise Import::Error, "#{uri.host} answered #{response.code} #{response.message}".strip + '.'
        end
      end
    end
  rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, IO::TimeoutError
    raise Import::Error, 'The page took too long to load.'
  rescue EOFError
    raise Import::Error, "The page from #{uri.host} ended before it finished."
  rescue OpenSSL::SSL::SSLError
    raise Import::Error, "#{uri.host}'s secure connection couldn't be verified."
  rescue SystemCallError, IOError, SocketError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError
    raise Import::Error, "Couldn't connect to #{uri.host}."
  end

  def request_for(uri)
    Net::HTTP::Get.new(uri, 'Accept' => ACCEPT, 'Accept-Encoding' => ENCODINGS, 'Accept-Language' => LANGUAGE, 'User-Agent' => USER_AGENT)
  end

  def resolve(host, port)
    addresses = Addrinfo.getaddrinfo(host, port, nil, :STREAM, timeout: remaining).map(&:ip_address).uniq
    raise Import::Error, "Couldn't find #{host}." if addresses.empty?
    addresses
  rescue Socket::ResolutionError, IO::TimeoutError
    raise Import::Error, "Couldn't find #{host}."
  end

  def too_large!
    raise Import::Error, "The page is larger than #{ActiveSupport::NumberHelper.number_to_human_size(@limit)}."
  end

  def trailing!(uri)
    raise Import::Error, "#{uri.host} sent data after the end of the compressed page."
  end

end
