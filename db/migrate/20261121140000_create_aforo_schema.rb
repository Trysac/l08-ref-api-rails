# The Aforo schema (spec §2) on SQLite. `seq` is the creation order that breaks ties (spec §3.3);
# `uid` is the public lower-case UUIDv7 (the wire "id"; ActiveRecord reserves `id` for the key). Timestamps are UTC. CHECK constraints and a partial
# unique index back the booking rules (sheet section 4).
class CreateAforoSchema < ActiveRecord::Migration[8.1]
  def change
    create_table :users, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :email, null: false
      t.string :email_lower, null: false, index: { unique: true }
      t.string :display_name, null: false
      t.string :locale, null: false
      t.string :password_hash, null: false
      t.datetime :created_at, null: false
    end

    create_table :organizations, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :name, null: false
      t.string :slug, null: false, index: { unique: true }
      t.string :locale, null: false
      t.datetime :created_at, null: false
    end

    create_table :memberships, primary_key: :seq do |t|
      t.string :org_id, null: false
      t.string :user_id, null: false, index: true
      t.string :role, null: false
      t.integer :version, null: false, default: 1
      t.datetime :created_at, null: false
      t.index %i[org_id user_id], unique: true
      t.check_constraint "role IN ('owner', 'staff', 'member')", name: "ck_memberships_role"
    end

    create_table :venues, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :org_id, null: false, index: true
      t.string :name, null: false
      t.string :address
      t.string :timezone, null: false
      t.integer :version, null: false, default: 1
      t.datetime :created_at, null: false
      t.datetime :updated_at, null: false
    end

    create_table :events, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :org_id, null: false
      t.string :venue_id, null: false
      t.string :title, null: false
      t.string :description
      t.datetime :start_at, null: false
      t.datetime :end_at, null: false
      t.integer :capacity, null: false
      t.boolean :waitlist_enabled, null: false, default: false
      t.integer :cancellation_window_minutes, null: false, default: 120
      t.string :status, null: false
      t.integer :seats_taken, null: false, default: 0
      t.integer :waitlist_taken, null: false, default: 0
      t.integer :version, null: false, default: 1
      t.datetime :created_at, null: false
      t.datetime :updated_at, null: false
      t.index %i[org_id start_at]
      t.check_constraint "seats_taken >= 0 AND seats_taken <= capacity", name: "ck_events_seats"
      t.check_constraint "waitlist_taken >= 0", name: "ck_events_waitlist"
      t.check_constraint "status IN ('draft', 'published', 'cancelled')", name: "ck_events_status"
    end

    create_table :bookings, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :org_id, null: false
      t.string :event_id, null: false
      t.string :user_id, null: false
      t.integer :seats, null: false
      t.string :status, null: false
      t.datetime :created_at, null: false
      t.datetime :updated_at, null: false
      t.datetime :cancelled_at
      t.datetime :checked_in_at
      t.index %i[event_id status]
      t.index %i[org_id user_id]
      # RN-02: one active booking per user and event (checked-in counts as active, like the oracle).
      t.index %i[event_id user_id], unique: true, name: "ix_bookings_event_user_active",
        where: "status IN ('confirmed', 'waitlisted', 'checked_in')"
      t.check_constraint "seats BETWEEN 1 AND 6", name: "ck_bookings_seats"
    end

    create_table :refresh_tokens, id: false do |t|
      t.string :token_hash, null: false, primary_key: true
      t.string :user_id, null: false
      t.string :family_id, null: false, index: true
      t.datetime :expires_at, null: false, index: true
      t.boolean :used, null: false, default: false
    end

    create_table :revoked_families, id: false do |t|
      t.string :family_id, null: false, primary_key: true
    end

    create_table :idempotency_records, id: false do |t|
      t.string :user_id, null: false
      t.string :key, null: false
      t.string :body_hash, null: false
      t.integer :status, null: false
      t.binary :response_body, null: false
      t.string :content_language
      t.string :location
      t.datetime :expires_at, null: false, index: true
      t.index %i[user_id key], unique: true
    end

    create_table :webhook_subscriptions, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :org_id, null: false
      t.string :url, null: false
      t.text :events_json, null: false
      t.string :description
      t.binary :sealed_secret, null: false
      t.boolean :active, null: false, default: true
      t.integer :version, null: false, default: 1
      t.datetime :created_at, null: false
      t.index %i[org_id active]
    end

    create_table :webhook_deliveries, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :webhook_id, null: false, index: true
      t.string :org_id, null: false
      t.string :event_type, null: false
      t.string :payload_id, null: false
      t.string :resource_id, null: false
      t.binary :body, null: false
      t.string :trace_id, null: false
      t.string :status, null: false
      t.integer :attempts, null: false, default: 0
      t.integer :response_status
      t.datetime :last_attempt_at
      t.datetime :next_attempt_at
      # Real-clock due time and lease: back-off never follows the fixed business clock (spec §3.8).
      t.bigint :due_unix_ms, null: false
      t.bigint :lease_until_unix_ms, null: false, default: 0
      t.boolean :redeliver_requested, null: false, default: false
      t.datetime :created_at, null: false
      t.index %i[status webhook_id resource_id]
    end

    create_table :audit_entries, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :org_id, null: false
      t.datetime :at, null: false
      t.string :actor_id
      t.string :action, null: false
      t.string :resource_type, null: false
      t.string :resource_id, null: false
      t.text :patch_json, null: false
      t.string :trace_id, null: false
      t.index %i[org_id seq]
    end

    create_table :calendar_tokens, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :org_id, null: false
      t.datetime :created_at, null: false
      t.boolean :revoked, null: false, default: false
    end
  end
end
