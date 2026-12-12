class User < ApplicationRecord
  has_secure_password
  # Kept as it is, not digested: it has to be read again to set up the Shortcut
  has_secure_token :import_token

  belongs_to :cookbook

end
