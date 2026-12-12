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

ActiveRecord::Schema[8.1].define(version: 2026_12_12_180000) do
  create_table "action_text_rich_texts", force: :cascade do |t|
    t.text "body"
    t.datetime "created_at", precision: nil, null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["record_type", "record_id", "name"], name: "index_action_text_rich_texts_uniqueness", unique: true
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", precision: nil, null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", precision: nil, null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "books", force: :cascade do |t|
    t.integer "cookbook_id", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cookbook_id", "name"], name: "index_books_on_cookbook_id_and_name", unique: true
    t.index ["cookbook_id"], name: "index_books_on_cookbook_id"
  end

  create_table "cookbooks", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.string "param"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["param"], name: "index_cookbooks_on_param", unique: true
  end

  create_table "cooks", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.date "date"
    t.bigint "recipe_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["recipe_id"], name: "index_cooks_on_recipe_id"
  end

  create_table "imports", force: :cascade do |t|
    t.integer "cookbook_id", null: false
    t.integer "recipe_id"
    t.integer "section_id"
    t.string "url", null: false
    t.string "final_url"
    t.string "source", default: "fetch", null: false
    t.text "body"
    t.string "state", default: "pending", null: false
    t.integer "attempt", default: 0, null: false
    t.string "error"
    t.json "adjustments", default: []
    t.json "source_ingredients", default: []
    t.string "model"
    t.integer "input_tokens"
    t.integer "output_tokens"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cookbook_id", "url"], name: "index_imports_on_cookbook_id_and_url", unique: true
    t.index ["cookbook_id"], name: "index_imports_on_cookbook_id"
    t.index ["recipe_id"], name: "index_imports_on_recipe_id", unique: true
    t.index ["section_id"], name: "index_imports_on_section_id"
  end

  create_table "recipes", force: :cascade do |t|
    t.integer "cookbook_id"
    t.integer "cooks_count", default: 0
    t.datetime "created_at", precision: nil, null: false
    t.date "last_cooked_on"
    t.string "link"
    t.string "name"
    t.bigint "parent_id"
    t.integer "section_id"
    t.datetime "updated_at", precision: nil, null: false
    t.string "kid_status"
    t.integer "book_id"
    t.integer "book_page"
    t.boolean "trial", default: false, null: false
    t.index ["book_id"], name: "index_recipes_on_book_id"
    t.index ["cookbook_id"], name: "index_recipes_on_cookbook_id"
    t.index ["parent_id"], name: "index_recipes_on_parent_id"
    t.index ["section_id", "name"], name: "index_recipes_on_section_id_and_name"
    t.check_constraint "NOT trial OR (section_id IS NULL AND parent_id IS NULL)", name: "recipes_trial_stands_alone"
  end

  create_table "sections", force: :cascade do |t|
    t.bigint "cookbook_id"
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.integer "position"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["cookbook_id", "position"], name: "index_sections_on_cookbook_id_and_position"
    t.index ["cookbook_id"], name: "index_sections_on_cookbook_id"
  end

  create_table "users", force: :cascade do |t|
    t.bigint "cookbook_id"
    t.datetime "created_at", precision: nil, null: false
    t.string "email"
    t.string "first_name"
    t.string "last_name"
    t.string "password_digest"
    t.datetime "updated_at", precision: nil, null: false
    t.string "import_token"
    t.index ["cookbook_id"], name: "index_users_on_cookbook_id"
    t.index ["import_token"], name: "index_users_on_import_token", unique: true
  end

  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "cooks", "recipes"
  add_foreign_key "imports", "cookbooks"
  add_foreign_key "imports", "recipes"
  add_foreign_key "imports", "sections", on_delete: :nullify
  add_foreign_key "recipes", "recipes", column: "parent_id"
  add_foreign_key "sections", "cookbooks"
  add_foreign_key "users", "cookbooks"
end
