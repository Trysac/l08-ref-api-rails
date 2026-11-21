# Spec 2.0 (RN-15, issue #3): addMember stores an invitation keyed by (org, lower-case email) and
# never looks the account up; the membership is created when the invitee accepts. `expired` is
# derived on the wire from expires_at, so the stored status is pending, accepted or revoked.
class CreateInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :invitations, primary_key: :seq do |t|
      t.string :uid, null: false, index: { unique: true }
      t.string :org_id, null: false
      t.string :email, null: false, index: true
      t.string :role, null: false
      t.string :status, null: false
      t.datetime :created_at, null: false
      t.datetime :expires_at, null: false
      t.index %i[org_id email]
      t.check_constraint "role IN ('owner', 'staff', 'member')", name: "ck_invitations_role"
      t.check_constraint "status IN ('pending', 'accepted', 'revoked')", name: "ck_invitations_status"
    end
  end
end
