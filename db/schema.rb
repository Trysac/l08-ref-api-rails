# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_11_21_220000) do
  create_table "audit_entries", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "org_id", null: false
    t.datetime "at", null: false
    t.string "actor_id"
    t.string "action", null: false
    t.string "resource_type", null: false
    t.string "resource_id", null: false
    t.text "patch_json", null: false
    t.string "trace_id", null: false
    t.index ["org_id", "seq"], name: "index_audit_entries_on_org_id_and_seq"
    t.index ["uid"], name: "index_audit_entries_on_uid", unique: true
  end

  create_table "bookings", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "org_id", null: false
    t.string "event_id", null: false
    t.string "user_id", null: false
    t.integer "seats", null: false
    t.string "status", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "cancelled_at"
    t.datetime "checked_in_at"
    t.index ["event_id", "status"], name: "index_bookings_on_event_id_and_status"
    t.index ["event_id", "user_id"], name: "ix_bookings_event_user_active", unique: true, where: "status IN ('confirmed', 'waitlisted', 'checked_in')"
    t.index ["org_id", "user_id"], name: "index_bookings_on_org_id_and_user_id"
    t.index ["uid"], name: "index_bookings_on_uid", unique: true
    t.check_constraint "seats BETWEEN 1 AND 6", name: "ck_bookings_seats"
  end

  create_table "calendar_tokens", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "org_id", null: false
    t.datetime "created_at", null: false
    t.boolean "revoked", default: false, null: false
    t.index ["uid"], name: "index_calendar_tokens_on_uid", unique: true
  end

  create_table "events", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "org_id", null: false
    t.string "venue_id", null: false
    t.string "title", null: false
    t.string "description"
    t.datetime "start_at", null: false
    t.datetime "end_at", null: false
    t.integer "capacity", null: false
    t.boolean "waitlist_enabled", default: false, null: false
    t.integer "cancellation_window_minutes", default: 120, null: false
    t.string "status", null: false
    t.integer "seats_taken", default: 0, null: false
    t.integer "waitlist_taken", default: 0, null: false
    t.integer "version", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "start_at"], name: "index_events_on_org_id_and_start_at"
    t.index ["uid"], name: "index_events_on_uid", unique: true
    t.check_constraint "seats_taken >= 0 AND seats_taken <= capacity", name: "ck_events_seats"
    t.check_constraint "status IN ('draft', 'published', 'cancelled')", name: "ck_events_status"
    t.check_constraint "waitlist_taken >= 0", name: "ck_events_waitlist"
  end

  create_table "idempotency_records", id: false, force: :cascade do |t|
    t.string "user_id", null: false
    t.string "key", null: false
    t.string "body_hash", null: false
    t.integer "status", null: false
    t.binary "response_body", null: false
    t.string "content_language"
    t.string "location"
    t.datetime "expires_at", null: false
    t.index ["expires_at"], name: "index_idempotency_records_on_expires_at"
    t.index ["user_id", "key"], name: "index_idempotency_records_on_user_id_and_key", unique: true
  end

  create_table "invitations", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "org_id", null: false
    t.string "email", null: false
    t.string "role", null: false
    t.string "status", null: false
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.index ["email"], name: "index_invitations_on_email"
    t.index ["org_id", "email"], name: "index_invitations_on_org_id_and_email"
    t.index ["uid"], name: "index_invitations_on_uid", unique: true
    t.check_constraint "role IN ('owner', 'staff', 'member')", name: "ck_invitations_role"
    t.check_constraint "status IN ('pending', 'accepted', 'revoked')", name: "ck_invitations_status"
  end

  create_table "memberships", primary_key: "seq", force: :cascade do |t|
    t.string "org_id", null: false
    t.string "user_id", null: false
    t.string "role", null: false
    t.integer "version", default: 1, null: false
    t.datetime "created_at", null: false
    t.index ["org_id", "user_id"], name: "index_memberships_on_org_id_and_user_id", unique: true
    t.index ["user_id"], name: "index_memberships_on_user_id"
    t.check_constraint "role IN ('owner', 'staff', 'member')", name: "ck_memberships_role"
  end

  create_table "organizations", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "name", null: false
    t.string "slug", null: false
    t.string "locale", null: false
    t.datetime "created_at", null: false
    t.index ["slug"], name: "index_organizations_on_slug", unique: true
    t.index ["uid"], name: "index_organizations_on_uid", unique: true
  end

  create_table "refresh_tokens", primary_key: "token_hash", id: :string, force: :cascade do |t|
    t.string "user_id", null: false
    t.string "family_id", null: false
    t.datetime "expires_at", null: false
    t.boolean "used", default: false, null: false
    t.index ["expires_at"], name: "index_refresh_tokens_on_expires_at"
    t.index ["family_id"], name: "index_refresh_tokens_on_family_id"
  end

  create_table "revoked_families", primary_key: "family_id", id: :string, force: :cascade do |t|
  end

  create_table "users", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "email", null: false
    t.string "email_lower", null: false
    t.string "display_name", null: false
    t.string "locale", null: false
    t.string "password_hash", null: false
    t.datetime "created_at", null: false
    t.index ["email_lower"], name: "index_users_on_email_lower", unique: true
    t.index ["uid"], name: "index_users_on_uid", unique: true
  end

  create_table "venues", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "org_id", null: false
    t.string "name", null: false
    t.string "address"
    t.string "timezone", null: false
    t.integer "version", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id"], name: "index_venues_on_org_id"
    t.index ["uid"], name: "index_venues_on_uid", unique: true
  end

  create_table "webhook_deliveries", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "webhook_id", null: false
    t.string "org_id", null: false
    t.string "event_type", null: false
    t.string "payload_id", null: false
    t.string "resource_id", null: false
    t.binary "body", null: false
    t.string "trace_id", null: false
    t.string "status", null: false
    t.integer "attempts", default: 0, null: false
    t.integer "response_status"
    t.datetime "last_attempt_at"
    t.datetime "next_attempt_at"
    t.bigint "due_unix_ms", null: false
    t.bigint "lease_until_unix_ms", default: 0, null: false
    t.boolean "redeliver_requested", default: false, null: false
    t.datetime "created_at", null: false
    t.index ["status", "webhook_id", "resource_id"], name: "idx_on_status_webhook_id_resource_id_13343d072e"
    t.index ["uid"], name: "index_webhook_deliveries_on_uid", unique: true
    t.index ["webhook_id"], name: "index_webhook_deliveries_on_webhook_id"
  end

  create_table "webhook_subscriptions", primary_key: "seq", force: :cascade do |t|
    t.string "uid", null: false
    t.string "org_id", null: false
    t.string "url", null: false
    t.text "events_json", null: false
    t.string "description"
    t.binary "sealed_secret", null: false
    t.boolean "active", default: true, null: false
    t.integer "version", default: 1, null: false
    t.datetime "created_at", null: false
    t.index ["org_id", "active"], name: "index_webhook_subscriptions_on_org_id_and_active"
    t.index ["uid"], name: "index_webhook_subscriptions_on_uid", unique: true
  end
end
