cookbook = Cookbook.where(name: 'Sample Kitchen').first_or_create

cookbook.users.where( email: 'sam@example.com').first_or_create(first_name: 'Sam', last_name: 'Example', password: 'password1234', password_confirmation: 'password1234')
cookbook.users.where( email: 'alex@example.com').first_or_create(first_name: 'Alex', last_name: 'Example', password: 'password1234', password_confirmation: 'password1234')
