class RevokedFamily < ApplicationRecord
  self.table_name = "revoked_families"
  self.primary_key = "family_id"
end
