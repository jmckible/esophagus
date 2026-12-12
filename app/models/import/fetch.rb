# The only code that makes outbound requests: pages through .call, photos
# through .get. Every hop is checked against the destination policy and then
# connected to by the address that was checked, so a second DNS answer can't
# slip in between the check and the connection.
class Import::Fetch

  ACCEPT     = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8'
  LANGUAGE   = 'en-US,en;q=0.9'
  LIMIT      = 5.megabytes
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

  # body is the bytes as fetched; charset is the header's, if it named one.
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

  def self.encoding_for(charset, body)
    charset ||= body.byteslice(0, 4096).to_s.b[/<meta[^>]+charset\s*=\s*["']?([\w.:-]+)/i, 1]
    encoding = Encoding.find(charset.to_s)
    # Browsers read the Latin-1 and ASCII labels as Windows-1252, and pages rely on it.
    [Encoding::ISO_8859_1, Encoding::US_ASCII].include?(encoding) ? Encoding::Windows_1252 : encoding
  rescue ArgumentError
    Encoding::UTF_8
  end

  # A Response with the body's bytes untouched, whatever the content type.
  def self.get(url, limit: LIMIT)
    new(limit).get(url)
  end

  def self.native(ip)
    ip.ipv6? && ip.ipv4_mapped? ? ip.native : ip
  end

  def self.transcode(body, charset)
    body.dup.force_encoding(encoding_for(charset, body)).encode('UTF-8', invalid: :replace, undef: :replace, replace: '').scrub('')
  rescue EncodingError
    body.dup.force_encoding('UTF-8').scrub('')
  end

  # Absolute http(s) with a host and no userinfo. Returns the URI.
  def self.uri(url)
    uri = URI.parse(url.to_s.strip)
    raise Import::Error, "That isn't a web address." unless uri.is_a?(URI::HTTP) && uri.host.present?
    raise Import::Error, "Links with a username or password in them can't be imported." if uri.userinfo
    uri
  rescue URI::InvalidURIError
    raise Import::Error, "That isn't a web address."
  end

  def initialize(limit)
    @limit = limit
  end

  def get(url)
    @deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + self.class::TIMEOUT
    uri = self.class.uri(url)
    (REDIRECTS + 1).times do
      response = request(uri)
      return response if response.is_a?(Response)
      uri = response
    end
    raise Import::Error, "#{uri.host} redirected too many times."
  end

  private

  def address_for(uri)
    addresses = resolve(uri.hostname, uri.port).map { self.class.native(IPAddr.new(it)) }
    raise Import::Error, "#{uri.host} isn't on the public internet." unless addresses.all? { self.class.allowed?(it) }
    addresses.min_by { it.ipv4? ? 0 : 1 }.to_s
  end

  def read(http, response)
    body = +''.b
    response.read_body do |chunk|
      body << chunk
      raise Import::Error, "The page is larger than #{ActiveSupport::NumberHelper.number_to_human_size(@limit)}." if body.bytesize > @limit
      http.read_timeout = remaining
    end
    body
  end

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

  # A Response, or the URI a redirect points to. The body is read under the
  # limit whatever the status, since Net::HTTP reads it in full otherwise.
  def request(uri)
    http = Net::HTTP.new(uri.hostname, uri.port, nil)
    http.ipaddr        = address_for(uri)
    http.use_ssl       = uri.scheme == 'https'
    http.max_retries   = 0
    http.open_timeout  = remaining
    http.read_timeout  = remaining
    http.write_timeout = remaining

    http.start do
      http.request(request_for(uri)) do |response|
        body = read(http, response)
        case response
        when Net::HTTPSuccess
          return Response.new(body:, charset: response.type_params['charset'], content_type: response.content_type.to_s.downcase, final_url: uri.to_s)
        when Net::HTTPMovedPermanently, Net::HTTPFound, Net::HTTPSeeOther, Net::HTTPTemporaryRedirect, Net::HTTPPermanentRedirect
          return redirect_target(uri, response)
        else
          raise Import::Error, "#{uri.host} wants a browser check before it shows the page." if response['cf-mitigated'] == 'challenge'
          raise Import::Error, "#{uri.host} answered #{response.code} #{response.message}".strip + '.'
        end
      end
    end
  rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, IO::TimeoutError
    raise Import::Error, 'The page took too long to load.'
  rescue OpenSSL::SSL::SSLError
    raise Import::Error, "#{uri.host}'s secure connection couldn't be verified."
  rescue SystemCallError, IOError, SocketError, Net::HTTPBadResponse, Zlib::Error
    raise Import::Error, "Couldn't connect to #{uri.host}."
  end

  def request_for(uri)
    Net::HTTP::Get.new(uri).tap do |request|
      request['Accept']          = ACCEPT
      request['Accept-Language'] = LANGUAGE
      request['User-Agent']      = USER_AGENT
    end
  end

  def resolve(host, port)
    addresses = Addrinfo.getaddrinfo(host, port, nil, :STREAM, timeout: remaining).map(&:ip_address).uniq
    raise Import::Error, "Couldn't find #{host}." if addresses.empty?
    addresses
  rescue Socket::ResolutionError, IO::TimeoutError
    raise Import::Error, "Couldn't find #{host}."
  end

end
