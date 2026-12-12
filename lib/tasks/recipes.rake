namespace :recipes do

  # Attaches a photo from a URL, usually the source page's og:image:
  #   bin/rails recipes:photo ID=6 URL=https://...
  task photo: :environment do
    recipe = Recipe.find(ENV.fetch('ID'))
    recipe.attach_photo_from(ENV.fetch('URL'))
    puts "Attached #{recipe.photo.filename} (#{recipe.photo.byte_size / 1024} KB) to ##{recipe.id} #{recipe.name}"
  rescue Import::Error, ActiveRecord::RecordInvalid => e
    abort e.message
  end

  # Receives one recipe from bin/push-recipe as JSON on stdin and replaces
  # production's instructions and source (link, book, page), plus its photo
  # when one is sent. The name guards against dev and production ids drifting
  # apart, and a production edit newer than dev's copy is never overwritten.
  # Prints what it replaced for the caller to keep as a backup.
  task import: :environment do
    payload = JSON.parse($stdin.read)
    recipe = Recipe.kept.find(payload.fetch('id'))
    abort "Name mismatch: production ##{recipe.id} is #{recipe.name.inspect}, not #{payload['name'].inspect}" unless recipe.name == payload['name']

    current = recipe.instructions&.body&.to_html.to_s
    if recipe.instructions&.updated_at&.after?(Time.iso8601(payload.fetch('edited_at'))) && current != payload['instructions']
      abort "Skipped ##{recipe.id} #{recipe.name}: edited on production #{recipe.instructions.updated_at.to_date}, after dev's copy"
    end

    backup = { link: recipe.link, book: recipe.book&.name, book_page: recipe.book_page, instructions: current }
    photo = payload['photo']
    replace_photo = photo && recipe.photo.blob&.checksum != photo['checksum']
    if replace_photo && recipe.photo.attached?
      backup[:photo] = { filename: recipe.photo.filename.to_s, data: Base64.strict_encode64(recipe.photo.download) }
    end
    puts "BACKUP #{backup.to_json}"

    recipe.link = payload['link'] if payload.key?('link')
    recipe.book_name = payload['book'] if payload.key?('book')
    recipe.book_page = payload['book_page'] if payload.key?('book_page')
    recipe.instructions = payload.fetch('instructions')
    if replace_photo
      recipe.photo.attach(io: StringIO.new(Base64.decode64(photo['data'])), filename: photo['filename'], content_type: photo['content_type'])
    end
    recipe.save!

    puts "Updated ##{recipe.id} #{recipe.name}#{' with photo' if replace_photo}"
  end

end
