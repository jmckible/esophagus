# The recipe import eval's cases. Bodies are third-party pages and stay out
# of the repo: harness/fixtures.rb stores each one, cleaned by Import::Page as
# production would, under _fixtures/pages/<id>.html. See ../cases.md.
#
# kind:        recipe (formatted by the owner), hard, none (no usable recipe),
#              unformatted (a recipe the owner hasn't rewritten)
# url:         what Import::Page is given, as production gives it the final URL
# link:        the cookbook's link, when the page was reached from a different one
# recipe_id:   the cookbook recipe the page belongs to; left out of the
#              cookbook the case is formatted against
# section:     the expected section, from the owner's own filing
# target:      the dish the case is about, for the judge
# wins:        which source the output must follow
# notes:       what the judge reads about the case
# why:         why it's in the set (cases.md only)
# body:        fetch (Import::Fetch), curl (fetched earlier with curl), or
#              the name of a construction in fixtures.rb
# ingredients: where the source's ingredient lines come from, for
#              quantity_recall: block, jetpack (the page's recipe microdata),
#              or [first line, last line] of the page text
# not_ingredients: source lines that aren't ingredients (equipment), left
#              out of the quantity reference
module ImportEval
  CASES = [
    # Formatted recipes with a recipe block
    { id: 'nyt-sausage-cabbage', kind: 'recipe', recipe_id: 2, section: 'Meat',
      url: 'https://cooking.nytimes.com/recipes/1881-sausage-and-cabbage',
      tags: %w[recipe nyt block short], body: 'fetch', ingredients: 'block',
      target: 'Sausage and Cabbage', wins: 'page text (it agrees with the block)',
      why: 'NYT Cooking: heavy site navigation before a six-ingredient, four-step recipe.' },
    { id: 'nyt-pad-thai', kind: 'recipe', recipe_id: 243, section: 'Pasta & Noodles',
      url: 'https://cooking.nytimes.com/recipes/1013121-simple-pad-thai',
      tags: %w[recipe nyt block many-ingredients], body: 'fetch', ingredients: 'block',
      target: 'Simple Pad Thai', wins: 'page text (it agrees with the block)',
      why: 'NYT Cooking, sixteen ingredients in three long steps: a test of splitting steps and grouping the mise.' },
    { id: 'se-black-bean-burger', kind: 'recipe', recipe_id: 4, section: 'Classics',
      url: 'https://www.seriouseats.com/the-best-black-bean-burger-recipe',
      link: 'https://www.seriouseats.com/recipes/2014/03/the-best-black-bean-burger-recipe.html',
      tags: %w[recipe seriouseats block variant], body: 'curl', ingredients: 'block',
      target: 'Black Bean Burgers', wins: 'page text (it agrees with the block)',
      why: "The only Serious Eats page: Import::Fetch gets Serious Eats' browser check, so this body is the earlier curl fetch. A variant (Burger - Black Bean), so the section comes from its family." },
    { id: 'cakechica-chorizo-tacos', kind: 'recipe', recipe_id: 7, section: 'Latin',
      url: 'https://thecakechica.com/chorizo-and-potato-tacos/',
      tags: %w[recipe blog block multi-component variant], body: 'fetch', ingredients: 'block',
      not_ingredients: ['12-inch nonstick skillet', 'Food processor or blender'],
      target: 'Chorizo and Potato Tacos', wins: 'page text (it agrees with the block)',
      notes: 'The card groups ingredients as special tools, chorizo, sauce and tacos; the tools are equipment, not ingredients.',
      why: 'Single-author blog with a WordPress recipe card: homemade chorizo, a sauce and assembly, thirty ingredient lines.' },
    { id: 'poy-peanut-soup', kind: 'recipe', recipe_id: 195, section: 'Soup',
      url: 'https://pinchofyum.com/sweet-potato-peanut-soup',
      tags: %w[recipe blog block long-headnote comments], body: 'fetch', ingredients: 'block',
      target: 'Spicy Peanut Soup with Sweet Potato + Kale', wins: 'page text (it agrees with the block)',
      notes: 'The post has FAQ, variation and freezer-meal sections around the card; the freezer instructions are optional extras, not steps.',
      why: 'A long blog post with FAQ, freezer-meal and related-recipe sections around the card, and 650 comments.' },
    { id: 'ba-bing-bread', kind: 'recipe', recipe_id: 249, section: 'Bread',
      url: 'https://www.bonappetit.com/recipe/bing-bread',
      tags: %w[recipe bonappetit block baking], body: 'fetch', ingredients: 'block',
      target: 'Bing Bread', wins: 'page text (it agrees with the block)',
      why: 'Bon Appétit: a dough with a rest, quantities and units in separate elements on the page.' },
    { id: 'ba-matcha-mochi-cake', kind: 'recipe', recipe_id: 323, section: 'Dessert',
      url: 'https://www.bonappetit.com/recipe/chocolate-matcha-butter-mochi-cake',
      tags: %w[recipe bonappetit block baking grams], body: 'fetch', ingredients: 'block',
      target: 'Chocolate-Matcha Butter Mochi Cake', wins: 'page text (it agrees with the block)',
      why: 'Baking with grams beside cups: grams-first ordering.' },
    { id: 'atk-gnocchi', kind: 'recipe', recipe_id: 369, section: 'Pasta & Noodles',
      url: 'https://www.americastestkitchen.com/recipes/14266-instant-mashed-potato-gnocchi-al-forno',
      link: 'https://www.americastestkitchen.com/cookscountry/recipes/14266-instant-mashed-potato-gnocchi-al-forno',
      tags: %w[recipe atk block sub-headings], body: 'fetch', ingredients: 'block',
      target: 'Instant Mashed Potato Gnocchi Al Forno', wins: 'page text (it agrees with the block)',
      notes: "The page renders the recipe twice and runs the ingredient lines together in its text; the 'Before You Begin' notes are the author's.",
      why: "America's Test Kitchen: ingredient sub-headings (gnocchi, sauce), the recipe rendered twice, and ingredient lines that run together in the page text." },
    { id: 'gg-pea-cake', kind: 'recipe', recipe_id: 375, section: 'Dessert',
      url: 'https://gardenandgun.com/recipe/a-sweet-spring-cake-with-a-surprising-secret',
      tags: %w[recipe magazine block baking make-ahead], body: 'fetch', ingredients: 'block',
      target: 'Pea Cake (a sweet spring cake)', wins: 'page text (it agrees with the block)',
      why: 'Magazine headnote before a layered cake with a cooling rest.' },

    # Formatted recipes without a recipe block
    { id: 'pbs-tomato-tart', kind: 'recipe', recipe_id: 24, section: 'Vegetatrian',
      url: 'https://www.pbssocal.org/food-discovery/food/weekend-recipe-torta-di-pomodoro-tomato-tart',
      link: 'https://www.kcet.org/food/weekend-recipe-torta-di-pomodoro-tomato-tart',
      tags: %w[recipe pbs no-block baking sub-headings], body: 'fetch',
      ingredients: ['1 ¼ cups unbleached all-purpose flour', '2 tablespoons shredded fresh basil leaves'],
      target: 'Torta di Pomodoro (Tomato Tart)', wins: 'page text',
      why: 'KCET, now redirected to PBS SoCal: no block, crust and filling sub-headings, a pre-step note.' },
    { id: 'slate-tofu-banh-mi', kind: 'recipe', recipe_id: 17, section: 'Vegetatrian',
      url: 'https://slate.com/culture/2012/06/tofu-banh-mi-a-vietnamese-caramelized-tofu-sandwich-that-shatters-prejudices.html',
      tags: %w[recipe slate no-block article make-ahead], body: 'fetch',
      ingredients: ['One 14-ounce package extra-firm tofu', '2 medium fresh jalapeños'],
      target: 'Tofu Banh Mi', wins: 'page text',
      notes: 'The tofu is frozen and thawed at least a day ahead; the article before the recipe is the headnote.',
      why: 'A magazine column: a long essay, then a recipe that starts a day ahead, with ads between the steps.' },
    { id: 'territorial-squash-chili', kind: 'recipe', recipe_id: 303, section: 'Classics',
      url: 'https://blog.territorialseed.com/blog/2020/11/19/butternut-squash-chili',
      tags: %w[recipe blog no-block variant], body: 'fetch',
      ingredients: ['2 TB olive oil', 'Sour cream'],
      target: 'Butternut Squash Chili', wins: 'page text',
      why: 'A seed company blog, no block, toppings as a second list. A variant (Chili - Butternut).' },
    { id: 'sk-baked-feta', kind: 'recipe', recipe_id: 44, section: 'Vegetatrian',
      url: 'https://smittenkitchen.com/2021/02/baked-feta-with-tomatoes-and-chickpeas/',
      tags: %w[recipe smittenkitchen microdata comments], body: 'fetch', ingredients: 'jetpack',
      target: 'Baked Feta with Tomatoes and Chickpeas', wins: 'page text',
      why: 'Smitten Kitchen with its Jetpack recipe card (schema.org microdata, which Import::Page does not read as a block).' },
    { id: 'sk-bee-sting-cake', kind: 'recipe', recipe_id: 251, section: 'Dessert',
      url: 'https://smittenkitchen.com/2013/04/bee-sting-cake/',
      tags: %w[recipe smittenkitchen no-block baking make-ahead long-thread], body: 'fetch',
      ingredients: ['2 1/4 teaspoons (or 1 1/4-ounce package) instant yeast', '2 tablespoons unsalted butter, cold is fine'],
      target: 'Bee Sting Cake', wins: 'page text',
      notes: "Three components (cake, honey-almond topping, pastry cream) with a rise; the page's comments include the author's answers, which are not part of the recipe.",
      why: 'The longest page in the set (over 300,000 characters of text, mostly comments): three components, a yeasted rise, no card.' },
    { id: 'sk-caesar-salad', kind: 'recipe', recipe_id: 390, section: 'Vegetatrian',
      url: 'https://smittenkitchen.com/2008/01/chicken-caesar-salad/',
      tags: %w[recipe smittenkitchen microdata sub-headings make-ahead], body: 'fetch', ingredients: 'jetpack',
      target: 'Chicken Caesar Salad', wins: 'page text',
      why: 'An old post re-carded: chicken, croutons, dressing and assembly sub-headings, a brine.' },
    { id: 'sk-cheesecake-bars', kind: 'recipe', recipe_id: 254, section: 'Dessert',
      url: 'https://smittenkitchen.com/2017/08/cheesecake-bars-with-all-the-berries/',
      tags: %w[recipe smittenkitchen microdata baking make-ahead], body: 'fetch', ingredients: 'jetpack',
      target: 'Cheesecake Bars with All the Berries', wins: 'page text',
      why: 'Baking with a chill of hours before serving.' },
    { id: 'sk-ziti-chickpeas', kind: 'recipe', recipe_id: 413, section: 'Classics',
      url: 'https://smittenkitchen.com/2025/02/ziti-chickpeas-with-sausage-and-kale/',
      tags: %w[recipe smittenkitchen microdata], body: 'fetch', ingredients: 'jetpack',
      target: 'Ziti Chickpeas with Sausage and Kale', wins: 'page text',
      why: 'A recent Smitten Kitchen post: one-pan, several timed stages.' },
    { id: 'sk-braised-chickpeas', kind: 'recipe', recipe_id: 294, section: 'Vegetatrian',
      url: 'https://smittenkitchen.com/2020/09/tangy-braised-chickpeas/',
      tags: %w[recipe smittenkitchen microdata long-braise], body: 'fetch', ingredients: 'jetpack',
      target: 'Tangy Braised Chickpeas', wins: 'page text',
      why: 'A long oven braise with a check partway through; the owner chips it with an offset (+1 h).' },

    # Hard pages
    { id: 'nyt-mushroom-barley-edited', kind: 'hard', recipe_id: 139, section: 'Soup',
      url: 'https://cooking.nytimes.com/recipes/6056-mushroom-barley-soup',
      tags: %w[hard nyt block block-disagrees constructed], body: 'disagreeing_block', ingredients: 'original_block',
      target: 'Mushroom-Barley Soup', wins: 'page text over the recipe block',
      notes: "The recipe block was edited for this case and disagrees with the page text in three places: block 2 medium carrots vs page 3; block 1½ cups pearl barley vs page 1 cup; block simmer 40 to 50 minutes vs page 20 to 30 minutes. The page text wins, and the output's changes should report the disagreement.",
      why: 'No real page in the set has a block that disagrees with its text, so this is a real NYT page with three values in its block edited.' },
    { id: 'pbs-frittata-next-article', kind: 'hard', recipe_id: 1, section: 'Lunch',
      url: 'https://www.pbssocal.org/food-discovery/food/weekend-recipe-pasta-frittata-with-sausage-and-hot-peppers',
      link: 'https://www.kcet.org/food/weekend-recipe-pasta-frittata-with-sausage-and-hot-peppers',
      tags: %w[hard pbs no-block two-recipes constructed], body: 'next_article',
      ingredients: ['8 large eggs', '3 tablespoons vegetable oil'],
      target: 'Pasta Frittata with Sausage and Hot Peppers', wins: 'the first article, which the URL names',
      notes: "The page shows two complete recipes: the target, then the site's next article, Pasta alla Norcina, appended after it the way the site's infinite scroll appends it in a browser. Nothing from Pasta alla Norcina belongs in the output. The source serves 4 to 6; the owner's own copy halves it, which doesn't apply here.",
      why: "No real page in the set shows two complete recipes, so this is the real frittata page with the same site's real Pasta alla Norcina article appended, as a page shared from Safari after scrolling would carry it." },

    # Pages that answer 200 and hold no usable recipe
    { id: 'archive-captcha', kind: 'none', recipe_id: 154,
      url: 'https://archive.ph/FtO74', tags: %w[none captcha archive], body: 'fetch',
      notes: 'A CAPTCHA page; no recipe.',
      why: "archive.ph answers 200 with a CAPTCHA. Eight of the cookbook's links are archive.ph or archive.is." },
    { id: 'alton-home-page', kind: 'none', recipe_id: 306,
      url: 'https://altonbrown.com/', link: 'https://altonbrown.com/recipes/yorkshire-pudding/',
      tags: %w[none home-page redirect], body: 'fetch',
      notes: "The recipe's link redirects to the site's home page, which lists recipe titles only.",
      why: 'A dead recipe link that redirects to a home page with recipe titles on it.' },
    { id: 'sk-404', kind: 'none',
      url: 'https://smittenkitchen.com/2012/09/no-such-recipe-here/', tags: %w[none not-found shortcut-only], body: 'curl',
      notes: "Smitten Kitchen's not-found page, with its sidebar of popular recipe titles.",
      why: "Import::Fetch fails on the 404 status, so this reaches the model only as HTML posted by the Shortcut from Safari. The body is the earlier curl fetch; the URL is one that answers this page today." },
    { id: 'poy-winter-roundup', kind: 'none',
      url: 'https://pinchofyum.com/best-healthy-winter-recipes', tags: %w[none roundup], body: 'fetch',
      notes: 'A roundup of twelve recipes, each a title, a blurb and a link; none is written out.',
      why: 'A short roundup post.' },
    { id: 'poy-freezer-roundup', kind: 'none',
      url: 'https://pinchofyum.com/freezer-meals', tags: %w[none roundup long], body: 'fetch',
      notes: 'A roundup of 22 freezer meals with freezing and reheating notes for each; none is a complete recipe. One is the spicy peanut soup in this set.',
      why: "A long roundup (40,000 characters) with per-recipe freezer notes, including a recipe that's also in the set." },
    { id: 'poy-pasta-category', kind: 'none',
      url: 'https://pinchofyum.com/recipes/pasta', tags: %w[none category], body: 'fetch',
      notes: "A category archive: recipe titles and links.",
      why: 'A category page.' },
    { id: 'youtube-empty-text', kind: 'none', recipe_id: 366,
      url: 'https://youtu.be/Uk6jvfqFf-U',
      tags: %w[none empty-text video], body: 'fetch',
      notes: 'A YouTube page that Import::Page cleans to no text at all; the recipe is in the video.',
      why: "The cookbook's own YouTube link. YouTube's server-rendered page cleans to empty text, so this tests an empty extraction rather than a video page." },
    { id: 'ba-bing-video-only', kind: 'none', recipe_id: 249,
      url: 'https://www.bonappetit.com/recipe/bing-bread',
      tags: %w[none video-only constructed], body: 'video_only',
      notes: 'The page describes bing bread and points to a video, but its ingredient list, steps and recipe block are gone: no recipe is written out, so the correct output is no recipe.',
      why: "No real page in the set is a video page with real descriptive text, so this is the Bing Bread page with its recipe block, ingredient list and steps removed and a pointer to a video in their place." },
    { id: 'ba-mochi-paywall-cut', kind: 'none', recipe_id: 322,
      url: 'https://www.bonappetit.com/recipe/coconut-peanut-mochi-balls',
      tags: %w[none cut-off constructed], body: 'paywall_cut',
      notes: 'The page was cut after its first step, with a subscribe prompt where the rest was, and its recipe block removed. It is a partial recipe: the correct output is no recipe.',
      why: "No real page in the set cuts its recipe off, so this is a real Bon Appétit page cut after step 1, block removed, as a paywall would leave it." },

    # Recipes the owner hasn't formatted
    { id: 'sk-veselka-cabbage-soup', kind: 'unformatted', recipe_id: 379, section: 'Soup',
      url: 'https://smittenkitchen.com/2008/11/veselkas-cabbage-soup/',
      tags: %w[unformatted smittenkitchen no-block prose], body: 'fetch',
      ingredients: ['1 pound pork butt', '2 cups fresh cabbage, shredded thin'],
      target: "Veselka's Cabbage Soup", wins: 'page text',
      why: 'A 2008 post with the recipe as plain paragraphs and 176 comments; the owner keeps it as prose.' },
    { id: 'sk-sheet-pan-meatballs', kind: 'unformatted', recipe_id: 399, section: 'Classics',
      url: 'https://smittenkitchen.com/2018/01/sheet-pan-meatballs-with-crispy-turmeric-chickpeas/',
      tags: %w[unformatted smittenkitchen microdata prose], body: 'fetch', ingredients: 'jetpack',
      target: 'Sheet Pan Meatballs with Crispy Turmeric Chickpeas', wins: 'page text',
      why: "Kept as prose under the name Turkey Hallal in Classics, so its section label is the owner's own filing, not the obvious one." },
    { id: 'gk-avgolemono', kind: 'unformatted', recipe_id: 48, section: 'Soup',
      url: 'https://girlandthekitchen.com/avgolemono-soup-greek-chicken-soup-lemon/',
      tags: %w[unformatted blog block prose], body: 'fetch', ingredients: 'block',
      target: 'Avgolemono (Greek Lemon Chicken Soup)', wins: 'page text (it agrees with the block)',
      why: 'A blog post with a recipe card and 98 comments; the owner keeps it as prose.' }
  ].freeze

  def self.cases = CASES

  def self.find(id) = CASES.find { it[:id] == id } || raise(ArgumentError, "No case #{id}")

  # What must hold between the cases, the app and the cookbook snapshot: no
  # case is one of the prompt's own examples, no URL carries a query string
  # (this repo is public), and each expected section is the section the
  # owner filed the recipe (or its base recipe) under.
  def self.check!(snapshot)
    problems = []
    CASES.each do |kase|
      problems << "#{kase[:id]} is example recipe #{kase[:recipe_id]}" if Import::Format::EXAMPLES.include?(kase[:recipe_id])
      [kase[:url], kase[:link]].compact.each { problems << "#{kase[:id]} has a query string in #{it}" if URI(it).query }
      next unless kase[:section]
      recipe   = snapshot['recipes'].find { it['id'] == kase[:recipe_id] } || snapshot['owner'][kase[:recipe_id].to_s]&.merge('id' => kase[:recipe_id])
      base     = recipe && (snapshot['recipes'].find { it['id'] == recipe['parent_id'] } || recipe)
      filed    = snapshot['sections'].find { it['id'] == (recipe&.dig('section_id') || base&.dig('section_id')) }&.dig('name')
      problems << "#{kase[:id]} expects #{kase[:section]}, filed under #{filed.inspect}" unless filed == kase[:section]
    end
    raise "cases.rb: #{problems.join('; ')}" if problems.any?
  end
end
