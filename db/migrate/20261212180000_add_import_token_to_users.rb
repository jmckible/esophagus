class AddImportTokenToUsers < ActiveRecord::Migration[8.1]
  def up
    add_column :users, :import_token, :string
    # The format has_secure_token generates. Quiet in both logs, so no token
    # reaches the deploy log, where the migration runs on boot: the migration's
    # own output, and the SQL Active Record logs at debug.
    quietly do
      select_values('SELECT id FROM users').each do |id|
        execute "UPDATE users SET import_token = #{quote(SecureRandom.base58(24))} WHERE id = #{Integer(id)}"
      end
    end
    add_index :users, :import_token, unique: true
  end

  def down
    remove_index :users, :import_token
    remove_column :users, :import_token
  end

  private

  def quietly(&)
    logger = ActiveRecord::Base.logger
    suppress_messages { logger ? logger.silence(&) : yield }
  end
end
