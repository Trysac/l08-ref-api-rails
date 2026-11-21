class IdempotencyRecord < ApplicationRecord
  self.table_name = "idempotency_records"
  self.primary_key = %i[user_id key]
end
