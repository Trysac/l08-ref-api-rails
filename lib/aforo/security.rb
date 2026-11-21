require "openssl"
require "base64"
require "resolv"
require "ipaddr"

module Aforo
  # ES256 access tokens with one P-256 key (spec §3.2). Validation pins the algorithm and the kid,
  # checks expiry on the business clock and rejects headers that let a token point at its own key.
  class TokenIssuer
    ACCESS_TTL = 15 * 60
    FORBIDDEN_HEADERS = %w[jwk jku x5u x5c crit].freeze

    attr_reader :kid

    def initialize(pem_path)
      @key = pem_path.present? ? OpenSSL::PKey::EC.new(File.read(pem_path)) : OpenSSL::PKey::EC.generate("prime256v1")
      raise "AFORO_JWT_PRIVATE_KEY_FILE: the key must be P-256" unless @key.group.curve_name == "prime256v1"
      @kid = OpenSSL::Digest::SHA256.hexdigest(@key.public_to_der)[0, 16]
    end

    def self.new_key_pem = OpenSSL::PKey::EC.generate("prime256v1").private_to_pem

    def issue(user_id, now)
      JWT.encode({ "sub" => user_id, "jti" => SecureRandom.uuid, "iat" => now.to_i, "exp" => now.to_i + ACCESS_TTL },
                 @key, "ES256", { "kid" => @kid })
    end

    # The sub of a valid token checked against now (business clock); nil otherwise.
    def verify(token, now)
      return nil if token.blank? || token.count(".") != 2
      segments = token.split(".", -1)
      # Canonical base64url only: the decoder ignores the spare bits of the last character, so a
      # token with that character changed would otherwise still verify (malleability).
      return nil unless segments.all? { |s| s.match?(/\A[A-Za-z0-9_-]+\z/) && b64(Base64.urlsafe_decode64(pad(s))) == s }
      header = JSON.parse(Base64.urlsafe_decode64(pad(segments.first)))
      return nil unless header.is_a?(Hash) && header["alg"] == "ES256" && header["kid"] == @kid
      return nil if FORBIDDEN_HEADERS.any? { |h| header.key?(h) }
      payload, = JWT.decode(token, @key, true, algorithm: "ES256", verify_expiration: false, verify_iat: false)
      exp = payload["exp"]
      return nil unless exp.is_a?(Integer) && Time.at(exp).utc > now && payload["jti"].present?
      payload["sub"].presence
    rescue JWT::DecodeError, JSON::ParserError, ArgumentError
      nil
    end

    def jwks
      point = @key.public_key.to_bn(:uncompressed).to_s(2)
      { "keys" => [ { "kty" => "EC", "kid" => @kid, "alg" => "ES256", "use" => "sig", "crv" => "P-256",
                      "x" => b64(point[1, 32]), "y" => b64(point[33, 32]) } ] }
    end

    private

    def b64(bytes) = Base64.urlsafe_encode64(bytes, padding: false)
    def pad(s) = s + ("=" * ((4 - (s.length % 4)) % 4))
  end

  # argon2id m = 19 MiB, t = 2, p = 1 (spec §3.2) as PHC strings. The argon2 gem's high-level API
  # only takes power-of-two memory, so this calls its raw binding (which releases the GVL) with
  # the exact parameters; at most four hashes run at once.
  module PasswordHasher
    MEMORY = 19 * 1024
    ITERATIONS = 2
    LANES = 1
    # Fewer slots than Puma threads, and a bounded wait: a login burst answers 429 instead of
    # parking every request thread (review S2).
    SLOTS = Concurrent::Semaphore.new(3)
    WAIT_SECONDS = 5

    module_function

    def derive(password, salt, memory, iterations, lanes, length)
      raise Problem.new("rate-limited", headers: { "Retry-After" => "1" }) unless SLOTS.try_acquire(1, WAIT_SECONDS)
      begin
        out = FFI::MemoryPointer.new(:char, length)
        pwd = FFI::MemoryPointer.from_string(password)
        s = FFI::MemoryPointer.new(:char, salt.bytesize).put_bytes(0, salt)
        rc = Argon2::Ext.argon2id_hash_raw(iterations, memory, lanes, pwd, password.bytesize, s, salt.bytesize, out, length)
        raise "argon2 failed: #{rc}" unless rc.zero?
        out.read_bytes(length)
      ensure
        SLOTS.release
      end
    end

    def hash(password)
      salt = SecureRandom.random_bytes(16)
      digest = derive(password, salt, MEMORY, ITERATIONS, LANES, 32)
      "$argon2id$v=19$m=#{MEMORY},t=#{ITERATIONS},p=#{LANES}$#{b64(salt)}$#{b64(digest)}"
    end

    def verify(phc, password)
      parts = phc.to_s.split("$")
      return false unless parts.length == 6 && parts[1] == "argon2id"
      settings = parts[3].split(",").to_h { |kv| k, v = kv.split("=", 2); [ k, Integer(v.to_s, exception: false) ] }
      m, t, p = settings.values_at("m", "t", "p")
      return false unless [ m, t, p ].all? { |x| x.is_a?(Integer) && x.positive? }
      salt = unb64(parts[4])
      want = unb64(parts[5])
      return false if want.empty? || want.bytesize > 64
      OpenSSL.fixed_length_secure_compare(derive(password, salt, m, t, p, want.bytesize), want)
    rescue ArgumentError
      false
    end

    def b64(bytes) = Base64.strict_encode64(bytes).delete("=")
    def unb64(s) = Base64.strict_decode64(s + ("=" * ((4 - (s.length % 4)) % 4)))
  end

  # HMAC-SHA256 signed opaque strings (cursors, calendar tokens): base64url(payload).base64url(mac).
  # Decoding must re-encode to the input, so a prefix or a trailing character invalidates it.
  class Signer
    def initialize(key) = @key = key || SecureRandom.random_bytes(32)

    def sign(payload) = "#{b64(payload)}.#{b64(OpenSSL::HMAC.digest('SHA256', @key, payload))}"

    def verify(value)
      return nil if value.blank?
      body, sig, extra = value.split(".", 3)
      return nil if sig.nil? || extra
      payload = Base64.urlsafe_decode64(pad(body))
      mac = Base64.urlsafe_decode64(pad(sig))
      return nil unless b64(payload) == body && b64(mac) == sig
      OpenSSL.fixed_length_secure_compare(OpenSSL::HMAC.digest("SHA256", @key, payload), mac) ? payload : nil
    rescue ArgumentError
      nil
    end

    private

    def b64(bytes) = Base64.urlsafe_encode64(bytes, padding: false)
    def pad(s) = s + ("=" * ((4 - (s.length % 4)) % 4))
  end

  # AES-256-GCM sealing of webhook secrets at rest (nonce || tag || ciphertext).
  class SecretBox
    def initialize(material)
      @key = material.present? ? OpenSSL::Digest::SHA256.digest(material) : SecureRandom.random_bytes(32)
    end

    def seal(secret)
      c = OpenSSL::Cipher.new("aes-256-gcm").encrypt
      c.key = @key
      nonce = SecureRandom.random_bytes(12)
      c.iv = nonce
      cipher = c.update(secret) + c.final
      nonce + c.auth_tag + cipher
    end

    def open(sealed)
      sealed = sealed.to_s.b
      return nil if sealed.bytesize < 28
      d = OpenSSL::Cipher.new("aes-256-gcm").decrypt
      d.key = @key
      d.iv = sealed[0, 12]
      d.auth_tag = sealed[12, 16]
      (d.update(sealed[28..]) + d.final).force_encoding("UTF-8")
    rescue OpenSSL::Cipher::CipherError
      nil
    end
  end

  # Webhook signature, SSRF guard and small helpers (spec §3.6).
  module Crypto
    NON_GLOBAL = %w[
      0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24
      192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24
      224.0.0.0/4 240.0.0.0/4 ::/96 ::1/128 ::ffff:0:0/96 ::ffff:0:0:0/96 64:ff9b::/96 64:ff9b:1::/48
      100::/64 2001::/32 2001:db8::/32 2002::/16 fc00::/7 fe80::/10 fec0::/10 ff00::/8
    ].map { |c| IPAddr.new(c) }.freeze

    module_function

    def sha256_hex(text) = OpenSSL::Digest::SHA256.hexdigest(text)
    def random_token(bytes) = Base64.urlsafe_encode64(SecureRandom.random_bytes(bytes), padding: false)
    def random_hex(bytes) = SecureRandom.hex(bytes)

    # t=<unix>,v1=<hex HMAC-SHA256(secret, "<t>.<body>")>; the key is the whole secret, whsec_ included.
    def webhook_signature(secret, unix, body) = "t=#{unix},v1=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{unix}.#{body}")}"

    # Globally routable unicast (IPv4-mapped addresses are judged as IPv4).
    def global_ip?(ip)
      ip = IPAddr.new(ip.to_s) unless ip.is_a?(IPAddr)
      ip = ip.native if ip.ipv4_mapped?
      return false if ip.to_s == "0.0.0.0" || ip.to_s == "::"
      NON_GLOBAL.none? { |net| net.family == ip.family && net.include?(ip) }
    rescue IPAddr::InvalidAddressError
      false
    end

    # An https URL whose every resolved address is global.
    def public_https?(url, resolver = method(:system_resolve))
      uri = URI.parse(url)
      return false unless uri.is_a?(URI::HTTPS) && uri.host.present?
      host = uri.host.delete_prefix("[").delete_suffix("]")
      addresses = ip_literal?(host) ? [ host ] : resolver.call(host)
      addresses.any? && addresses.all? { |a| global_ip?(a) }
    rescue URI::InvalidURIError, Resolv::ResolvError, SocketError, Timeout::Error
      false
    end

    def ip_literal?(host) = (IPAddr.new(host) && true rescue false)

    def system_resolve(host) = Timeout.timeout(3) { Resolv.getaddresses(host) }
  end
end
