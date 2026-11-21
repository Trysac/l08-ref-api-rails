class RefreshToken < ApplicationRecord
  self.table_name = "refresh_tokens"
  self.primary_key = "token_hash"
end
