# register, login, refresh, logout and me (spec §3.2).
class AuthController < ApplicationController
  REFRESH_TTL = 14 * 24 * 3600
  NO_STORE = { "Cache-Control" => "no-store" }.freeze

  def register
    data = validated("RegisterRequest")
    hash = Aforo::PasswordHasher.hash(data["password"]) # outside the write lock
    tx do
      email = data["email"]
      raise Aforo::Problem.new("email-taken") if User.exists?(email_lower: email.downcase)
      u = User.create!(uid: Aforo::App.new_id, email: email, email_lower: email.downcase, display_name: data["displayName"],
                       locale: data["locale"] || "en", password_hash: hash, created_at: now)
      reply(201, token_pair(u, nil), NO_STORE)
    end
  end

  def login
    data = validated("LoginRequest")
    u = User.find_by(email_lower: data["email"].downcase)
    # Equal work for an unknown email; argon2 runs outside the write lock.
    match = Aforo::PasswordHasher.verify(u&.password_hash || app.seed_hash, data["password"])
    raise Aforo::Problem.new("invalid-credentials") unless u && match
    tx { reply(200, token_pair(u, nil), NO_STORE) }
  end

  # Rotation; reusing a rotated token revokes the whole family (committed) → refresh-reused.
  def refresh
    data = validated("RefreshRequest")
    hash = Aforo::Crypto.sha256_hex(data["refreshToken"])
    reused = false
    body = tx do
      rec = RefreshToken.find_by(token_hash: hash) or raise Aforo::Problem.new("unauthorized")
      revoked = RevokedFamily.exists?(family_id: rec.family_id)
      u = User.find_by(uid: rec.user_id)
      raise Aforo::Problem.new("unauthorized") if revoked || u.nil? || rec.expires_at <= now
      if rec.used
        RevokedFamily.create!(family_id: rec.family_id)
        reused = true
        next nil # the revocation commits; the problem is rendered below
      end
      rec.update!(used: true)
      token_pair(u, rec.family_id)
    end
    raise Aforo::Problem.new("refresh-reused") if reused
    reply(200, body, NO_STORE)
  end

  def logout
    data = validated("RefreshRequest")
    hash = Aforo::Crypto.sha256_hex(data["refreshToken"])
    tx do
      rec = RefreshToken.find_by(token_hash: hash)
      if rec && rec.user_id == user_id && !RevokedFamily.exists?(family_id: rec.family_id)
        RevokedFamily.create!(family_id: rec.family_id)
      end
    end
    reply(204)
  end

  def me
    u = User.find_by!(uid: user_id)
    ms = Membership.joins("JOIN organizations o ON o.uid = memberships.org_id").where(user_id: u.uid)
                   .order("o.seq").pluck(:org_id, :role)
    body = Aforo::Views.user(u).merge("memberships" => ms.map { |org, role| { "orgId" => org, "role" => role } })
    reply(200, body, NO_STORE)
  end

  private

  def token_pair(u, family)
    refresh = Aforo::Crypto.random_token(32)
    RefreshToken.create!(token_hash: Aforo::Crypto.sha256_hex(refresh), user_id: u.uid, family_id: family || Aforo::App.new_id,
                         expires_at: now + REFRESH_TTL)
    { "accessToken" => app.issuer.issue(u.uid, now), "refreshToken" => refresh, "tokenType" => "Bearer",
      "expiresIn" => 900, "user" => Aforo::Views.user(u) }
  end
end
