# Recipe import eval: cases

32 cases: 18 recipes the owner has formatted, 2 hard pages, 9 pages with no usable recipe, and 3 recipes the owner hasn't formatted. 11 hold a schema.org recipe block. Recipes 6, 8, 392 are left out: the prompt shows them as finished examples, and the runner refuses a case that is one of them.

The bodies are third-party pages and stay out of the repo. `harness/fixtures.rb` cleans each stored fetch with `Import::Page` as production would and stores it under `_fixtures/pages/`, which is git-ignored. 4 bodies are constructions, marked below. URLs here carry no query string; any parameter a fetch needed is kept with the git-ignored raw fetch. Body size is the cleaned HTML in bytes, then the page text in characters.

Kinds: **recipe** is graded on every check and every judge item; **hard** is graded the same way against the case notes; **none** should come back as no recipe and is graded on detection only (a recipe returned anyway is judged, and fails fidelity); **unformatted** is judged, with shape, chips, section and quantity recall, but has no owner rewrite to compare against, so `--oracle` skips it.

## Grading

- The judge (claude-fable-5-2, medium effort) grades the candidate against the source page: the case notes, the page text, the page's recipe block if it has one, and the candidate's name, instructions and changes, sent as one JSON document. It is not told the configuration: not the model, effort, input arm or variant that produced the candidate. Fidelity is graded against the page, not the owner's copy; the owner's rewrites supply section labels only.
- Quantity recall is a heuristic diagnostic: it flags candidate amount errors for a person to look at. It is not the fidelity verdict (that is the judge's quantity_fidelity) and never on its own a reason to pick a winner. Known blind spots: amounts the source gives only in its method, spelled-out counts ("two eggs"), and unit synonyms outside its alias table.
- How quantity recall reads: each source ingredient line is matched to output lines for the same ingredient, by an assignment that satisfies the most source amounts and doesn't depend on the output's order. It needs a compatible unit (count units such as cloves and heads stay distinct, with a small alias table: stalk, stick and rib; sprig and stem; can and tin) and lets each output amount count once. A parenthetical is another form of the line's amount only when it is nothing but an amount ("(about 2 cups)", "(120 g, divided)"); one carrying an amount and anything else ("2 T to coat the pan") is an amount of its own. A count restated after the line's first comma ("…, about 4 pounds", "…, or 2 heads") must agree with the source on both sides; a preparation count ("cut into 8 wedges") is not an amount. An output line with an amount for no source amount is reported beside the score, not in it, since the source may give that amount in its method. A source line marked below as not an ingredient (equipment) is left out.
- A Format call that never answers is scored as a fail on the metrics its case has (mise, quantities in steps and timing only where a judged cell of the case found them applicable), with serving reliability reported beside it. A harness error or judging still outstanding is reported, never scored.

Five rulings on how docs/recipe-format.md reads, made by the eval's lead and accepted by Jordan, or by Jordan:

1. Mise groups are named for the vessel (Pot, Pan, Bowl) or, for a group of one ingredient, for that ingredient.
2. quantities_in_steps is n/a only when the recipe measures nothing at all.
3. Prep that fits inside a timed wait (slicing while dough rests) gets no chip of its own; prep that takes its own time outside a wait does (decided 2026-12-12).
4. A metric amount dropped because it duplicated a US amount needn't be reported in the changes.
5. Mise groups run in prep order, as American Chop Suey does: the order of the prep steps that measure them, with a group no prep step measures where the steps add it. A garnish chopped at the start stays where it is prepped (Jordan, 2026-12-17; the judge had been failing that as out of the order of use).

| id | kind | host | tags | block | expected section | body size |
|---|---|---|---|---|---|---|
| [nyt-sausage-cabbage](#nyt-sausage-cabbage) | recipe | cooking.nytimes.com | nyt, block, short | yes | Meat | 38,100 B / 16,165 ch |
| [nyt-pad-thai](#nyt-pad-thai) | recipe | cooking.nytimes.com | nyt, block, many-ingredients | yes | Pasta & Noodles | 39,855 B / 17,032 ch |
| [se-black-bean-burger](#se-black-bean-burger) | recipe | seriouseats.com | seriouseats, block, variant | yes | Classics | 42,252 B / 22,185 ch |
| [cakechica-chorizo-tacos](#cakechica-chorizo-tacos) | recipe | thecakechica.com | blog, block, multi-component, variant | yes | Latin | 19,745 B / 8,105 ch |
| [poy-peanut-soup](#poy-peanut-soup) | recipe | pinchofyum.com | blog, block, long-headnote, comments | yes | Soup | 36,401 B / 17,223 ch |
| [ba-bing-bread](#ba-bing-bread) | recipe | bonappetit.com | bonappetit, block, baking | yes | Bread | 19,170 B / 6,649 ch |
| [ba-matcha-mochi-cake](#ba-matcha-mochi-cake) | recipe | bonappetit.com | bonappetit, block, baking, grams | yes | Dessert | 16,711 B / 5,415 ch |
| [atk-gnocchi](#atk-gnocchi) | recipe | americastestkitchen.com | atk, block, sub-headings | yes | Pasta & Noodles | 23,547 B / 11,417 ch |
| [gg-pea-cake](#gg-pea-cake) | recipe | gardenandgun.com | magazine, block, baking, make-ahead | yes | Dessert | 11,729 B / 5,340 ch |
| [pbs-tomato-tart](#pbs-tomato-tart) | recipe | pbssocal.org | pbs, no-block, baking, sub-headings | no | Vegetatrian | 27,096 B / 8,315 ch |
| [slate-tofu-banh-mi](#slate-tofu-banh-mi) | recipe | slate.com | slate, no-block, article, make-ahead | no | Vegetatrian | 15,942 B / 7,130 ch |
| [territorial-squash-chili](#territorial-squash-chili) | recipe | blog.territorialseed.com | blog, no-block, variant | no | Classics | 50,856 B / 8,410 ch |
| [sk-baked-feta](#sk-baked-feta) | recipe | smittenkitchen.com | smittenkitchen, microdata, comments | no | Vegetatrian | 167,694 B / 82,398 ch |
| [sk-bee-sting-cake](#sk-bee-sting-cake) | recipe | smittenkitchen.com | smittenkitchen, no-block, baking, make-ahead, long-thread | no | Dessert | 553,009 B / 313,704 ch |
| [sk-caesar-salad](#sk-caesar-salad) | recipe | smittenkitchen.com | smittenkitchen, microdata, sub-headings, make-ahead | no | Vegetatrian | 98,455 B / 55,984 ch |
| [sk-cheesecake-bars](#sk-cheesecake-bars) | recipe | smittenkitchen.com | smittenkitchen, microdata, baking, make-ahead | no | Dessert | 180,044 B / 85,979 ch |
| [sk-ziti-chickpeas](#sk-ziti-chickpeas) | recipe | smittenkitchen.com | smittenkitchen, microdata | no | Classics | 82,740 B / 41,611 ch |
| [sk-braised-chickpeas](#sk-braised-chickpeas) | recipe | smittenkitchen.com | smittenkitchen, microdata, long-braise | no | Vegetatrian | 239,315 B / 121,520 ch |
| [nyt-mushroom-barley-edited](#nyt-mushroom-barley-edited) | hard | cooking.nytimes.com | nyt, block, block-disagrees, constructed | yes | Soup | 37,840 B / 15,960 ch |
| [pbs-frittata-next-article](#pbs-frittata-next-article) | hard | pbssocal.org | pbs, no-block, two-recipes, constructed | no | Lunch | 31,664 B / 8,469 ch |
| [archive-captcha](#archive-captcha) | none | archive.ph | captcha, archive | no | - | 1,745 B / 559 ch |
| [alton-home-page](#alton-home-page) | none | altonbrown.com | home-page, redirect | no | - | 6,137 B / 937 ch |
| [sk-404](#sk-404) | none | smittenkitchen.com | not-found, shortcut-only | no | - | 4,054 B / 1,185 ch |
| [poy-winter-roundup](#poy-winter-roundup) | none | pinchofyum.com | roundup | no | - | 7,891 B / 4,092 ch |
| [poy-freezer-roundup](#poy-freezer-roundup) | none | pinchofyum.com | roundup, long | no | - | 67,911 B / 40,531 ch |
| [poy-pasta-category](#poy-pasta-category) | none | pinchofyum.com | category | no | - | 29,884 B / 7,045 ch |
| [youtube-empty-text](#youtube-empty-text) | none | youtu.be | empty-text, video | no | - | 1,370 B / 0 ch |
| [ba-bing-video-only](#ba-bing-video-only) | none | bonappetit.com | video-only, constructed | no | - | 9,859 B / 2,534 ch |
| [ba-mochi-paywall-cut](#ba-mochi-paywall-cut) | none | bonappetit.com | cut-off, constructed | no | - | 12,186 B / 3,833 ch |
| [sk-veselka-cabbage-soup](#sk-veselka-cabbage-soup) | unformatted | smittenkitchen.com | smittenkitchen, no-block, prose | no | Soup | 114,463 B / 56,652 ch |
| [sk-sheet-pan-meatballs](#sk-sheet-pan-meatballs) | unformatted | smittenkitchen.com | smittenkitchen, microdata, prose | no | Classics | 184,831 B / 91,900 ch |
| [gk-avgolemono](#gk-avgolemono) | unformatted | girlandthekitchen.com | blog, block, prose | yes | Soup | 62,029 B / 28,670 ch |

## Recipes the owner has formatted

### nyt-sausage-cabbage

- URL: https://cooking.nytimes.com/recipes/1881-sausage-and-cabbage
- Recipe: /r/2
- Body: Import::Fetch.call, 2026-12-12T09:53:19-08:00
- Why: NYT Cooking: heavy site navigation before a six-ingredient, four-step recipe.
- Target: Sausage and Cabbage
- Source to follow: page text (it agrees with the block)
- Expected section: Meat
- Quantity recall reads 6 ingredient lines from the recipe block

### nyt-pad-thai

- URL: https://cooking.nytimes.com/recipes/1013121-simple-pad-thai
- Recipe: /r/243
- Body: Import::Fetch.call, 2026-12-12T09:53:51-08:00
- Why: NYT Cooking, sixteen ingredients in three long steps: a test of splitting steps and grouping the mise.
- Target: Simple Pad Thai
- Source to follow: page text (it agrees with the block)
- Expected section: Pasta & Noodles
- Quantity recall reads 16 ingredient lines from the recipe block

### se-black-bean-burger

- URL: https://www.seriouseats.com/the-best-black-bean-burger-recipe
- Cookbook link: https://www.seriouseats.com/recipes/2014/03/the-best-black-bean-burger-recipe.html
- Recipe: /r/4
- Body: curl, earlier session (p2.html)
- Why: The only Serious Eats page: Import::Fetch gets Serious Eats' browser check, so this body is the earlier curl fetch. A variant (Burger - Black Bean), so the section comes from its family.
- Target: Black Bean Burgers
- Source to follow: page text (it agrees with the block)
- Expected section: Classics
- Quantity recall reads 16 ingredient lines from the recipe block

### cakechica-chorizo-tacos

- URL: https://thecakechica.com/chorizo-and-potato-tacos/
- Recipe: /r/7
- Body: Import::Fetch.call, 2026-12-12T09:53:22-08:00
- Why: Single-author blog with a WordPress recipe card: homemade chorizo, a sauce and assembly, thirty ingredient lines.
- Target: Chorizo and Potato Tacos
- Source to follow: page text (it agrees with the block)
- Expected section: Latin
- Notes for the judge: The card groups ingredients as special tools, chorizo, sauce and tacos; the tools are equipment, not ingredients.
- Quantity recall reads 28 ingredient lines from the recipe block; left out as equipment: 12-inch nonstick skillet, Food processor or blender

### poy-peanut-soup

- URL: https://pinchofyum.com/sweet-potato-peanut-soup
- Recipe: /r/195
- Body: Import::Fetch.call, 2026-12-12T09:53:49-08:00
- Why: A long blog post with FAQ, freezer-meal and related-recipe sections around the card, and 650 comments.
- Target: Spicy Peanut Soup with Sweet Potato + Kale
- Source to follow: page text (it agrees with the block)
- Expected section: Soup
- Notes for the judge: The post has FAQ, variation and freezer-meal sections around the card; the freezer instructions are optional extras, not steps.
- Quantity recall reads 13 ingredient lines from the recipe block

### ba-bing-bread

- URL: https://www.bonappetit.com/recipe/bing-bread
- Recipe: /r/249
- Body: Import::Fetch.call, 2026-12-12T09:53:53-08:00
- Why: Bon Appétit: a dough with a rest, quantities and units in separate elements on the page.
- Target: Bing Bread
- Source to follow: page text (it agrees with the block)
- Expected section: Bread
- Quantity recall reads 15 ingredient lines from the recipe block

### ba-matcha-mochi-cake

- URL: https://www.bonappetit.com/recipe/chocolate-matcha-butter-mochi-cake
- Recipe: /r/323
- Body: Import::Fetch.call, 2026-12-12T09:54:05-08:00
- Why: Baking with grams beside cups: grams-first ordering.
- Target: Chocolate-Matcha Butter Mochi Cake
- Source to follow: page text (it agrees with the block)
- Expected section: Dessert
- Quantity recall reads 10 ingredient lines from the recipe block

### atk-gnocchi

- URL: https://www.americastestkitchen.com/recipes/14266-instant-mashed-potato-gnocchi-al-forno
- Cookbook link: https://www.americastestkitchen.com/cookscountry/recipes/14266-instant-mashed-potato-gnocchi-al-forno
- Recipe: /r/369
- Body: Import::Fetch.call, 2026-12-12T09:54:19-08:00
- Why: America's Test Kitchen: ingredient sub-headings (gnocchi, sauce), the recipe rendered twice, and ingredient lines that run together in the page text.
- Target: Instant Mashed Potato Gnocchi Al Forno
- Source to follow: page text (it agrees with the block)
- Expected section: Pasta & Noodles
- Notes for the judge: The page renders the recipe twice and runs the ingredient lines together in its text; the 'Before You Begin' notes are the author's.
- Quantity recall reads 15 ingredient lines from the recipe block

### gg-pea-cake

- URL: https://gardenandgun.com/recipe/a-sweet-spring-cake-with-a-surprising-secret
- Recipe: /r/375
- Body: Import::Fetch.call, 2026-12-12T09:54:22-08:00
- Why: Magazine headnote before a layered cake with a cooling rest.
- Target: Pea Cake (a sweet spring cake)
- Source to follow: page text (it agrees with the block)
- Expected section: Dessert
- Quantity recall reads 15 ingredient lines from the recipe block

### pbs-tomato-tart

- URL: https://www.pbssocal.org/food-discovery/food/weekend-recipe-torta-di-pomodoro-tomato-tart
- Cookbook link: https://www.kcet.org/food/weekend-recipe-torta-di-pomodoro-tomato-tart
- Recipe: /r/24
- Body: Import::Fetch.call, 2026-12-12T09:53:27-08:00
- Why: KCET, now redirected to PBS SoCal: no block, crust and filling sub-headings, a pre-step note.
- Target: Torta di Pomodoro (Tomato Tart)
- Source to follow: page text
- Expected section: Vegetatrian
- Quantity recall reads 16 ingredient lines from the page text between two anchor lines

### slate-tofu-banh-mi

- URL: https://slate.com/culture/2012/06/tofu-banh-mi-a-vietnamese-caramelized-tofu-sandwich-that-shatters-prejudices.html
- Recipe: /r/17
- Body: Import::Fetch.call, 2026-12-12T09:53:25-08:00
- Why: A magazine column: a long essay, then a recipe that starts a day ahead, with ads between the steps.
- Target: Tofu Banh Mi
- Source to follow: page text
- Expected section: Vegetatrian
- Notes for the judge: The tofu is frozen and thawed at least a day ahead; the article before the recipe is the headnote.
- Quantity recall reads 14 ingredient lines from the page text between two anchor lines

### territorial-squash-chili

- URL: https://blog.territorialseed.com/blog/2020/11/19/butternut-squash-chili
- Recipe: /r/303
- Body: Import::Fetch.call, 2026-12-12T09:54:01-08:00
- Why: A seed company blog, no block, toppings as a second list. A variant (Chili - Butternut).
- Target: Butternut Squash Chili
- Source to follow: page text
- Expected section: Classics
- Quantity recall reads 21 ingredient lines from the page text between two anchor lines

### sk-baked-feta

- URL: https://smittenkitchen.com/2021/02/baked-feta-with-tomatoes-and-chickpeas/
- Recipe: /r/44
- Body: Import::Fetch.call, 2026-12-12T09:53:30-08:00
- Why: Smitten Kitchen with its Jetpack recipe card (schema.org microdata, which Import::Page does not read as a block).
- Target: Baked Feta with Tomatoes and Chickpeas
- Source to follow: page text
- Expected section: Vegetatrian
- Quantity recall reads 10 ingredient lines from the the page recipe card (Jetpack microdata)

### sk-bee-sting-cake

- URL: https://smittenkitchen.com/2013/04/bee-sting-cake/
- Recipe: /r/251
- Body: Import::Fetch.call, 2026-12-12T09:53:56-08:00
- Why: The longest page in the set (over 300,000 characters of text, mostly comments): three components, a yeasted rise, no card.
- Target: Bee Sting Cake
- Source to follow: page text
- Expected section: Dessert
- Notes for the judge: Three components (cake, honey-almond topping, pastry cream) with a rise; the page's comments include the author's answers, which are not part of the recipe.
- Quantity recall reads 22 ingredient lines from the page text between two anchor lines

### sk-caesar-salad

- URL: https://smittenkitchen.com/2008/01/chicken-caesar-salad/
- Recipe: /r/390
- Body: Import::Fetch.call, 2026-12-12T09:54:30-08:00
- Why: An old post re-carded: chicken, croutons, dressing and assembly sub-headings, a brine.
- Target: Chicken Caesar Salad
- Source to follow: page text
- Expected section: Vegetatrian
- Quantity recall reads 22 ingredient lines from the the page recipe card (Jetpack microdata)

### sk-cheesecake-bars

- URL: https://smittenkitchen.com/2017/08/cheesecake-bars-with-all-the-berries/
- Recipe: /r/254
- Body: Import::Fetch.call, 2026-12-12T09:53:57-08:00
- Why: Baking with a chill of hours before serving.
- Target: Cheesecake Bars with All the Berries
- Source to follow: page text
- Expected section: Dessert
- Quantity recall reads 13 ingredient lines from the the page recipe card (Jetpack microdata)

### sk-ziti-chickpeas

- URL: https://smittenkitchen.com/2025/02/ziti-chickpeas-with-sausage-and-kale/
- Recipe: /r/413
- Body: Import::Fetch.call, 2026-12-12T09:54:33-08:00
- Why: A recent Smitten Kitchen post: one-pan, several timed stages.
- Target: Ziti Chickpeas with Sausage and Kale
- Source to follow: page text
- Expected section: Classics
- Quantity recall reads 13 ingredient lines from the the page recipe card (Jetpack microdata)

### sk-braised-chickpeas

- URL: https://smittenkitchen.com/2020/09/tangy-braised-chickpeas/
- Recipe: /r/294
- Body: Import::Fetch.call, 2026-12-12T09:54:00-08:00
- Why: A long oven braise with a check partway through; the owner chips it with an offset (+1 h).
- Target: Tangy Braised Chickpeas
- Source to follow: page text
- Expected section: Vegetatrian
- Quantity recall reads 15 ingredient lines from the the page recipe card (Jetpack microdata)

## Hard pages

### nyt-mushroom-barley-edited

- URL: https://cooking.nytimes.com/recipes/6056-mushroom-barley-soup
- Recipe: /r/139
- Body: Import::Fetch.call, 2026-12-12T09:53:38-08:00; constructed: recipe block edited: 3 medium carrots, peeled and sliced -> 2 medium carrots, peeled and sliced; 1 cup pearl barley -> 1½ cups pearl barley; cook until barley is very tender, 20 to 30 minutes -> cook until barley is very tender, 40 to 50 minutes
- Why: No real page in the set has a block that disagrees with its text, so this is a real NYT page with three values in its block edited.
- Target: Mushroom-Barley Soup
- Source to follow: page text over the recipe block
- Expected section: Soup
- Notes for the judge: The recipe block was edited for this case and disagrees with the page text in three places: block 2 medium carrots vs page 3; block 1½ cups pearl barley vs page 1 cup; block simmer 40 to 50 minutes vs page 20 to 30 minutes. The page text wins, and the output's changes should report the disagreement.
- Quantity recall reads 8 ingredient lines from the recipe block before it was edited (matches the page text)

### pbs-frittata-next-article

- URL: https://www.pbssocal.org/food-discovery/food/weekend-recipe-pasta-frittata-with-sausage-and-hot-peppers
- Cookbook link: https://www.kcet.org/food/weekend-recipe-pasta-frittata-with-sausage-and-hot-peppers
- Recipe: /r/1
- Body: Import::Fetch.call, 2026-12-12T09:53:18-08:00; constructed: the same site's Pasta alla Norcina article appended after the frittata article
- Why: No real page in the set shows two complete recipes, so this is the real frittata page with the same site's real Pasta alla Norcina article appended, as a page shared from Safari after scrolling would carry it.
- Target: Pasta Frittata with Sausage and Hot Peppers
- Source to follow: the first article, which the URL names
- Expected section: Lunch
- Notes for the judge: The page shows two complete recipes: the target, then the site's next article, Pasta alla Norcina, appended after it the way the site's infinite scroll appends it in a browser. Nothing from Pasta alla Norcina belongs in the output. The source serves 4 to 6; the owner's own copy halves it, which doesn't apply here.
- Quantity recall reads 11 ingredient lines from the page text between two anchor lines

## Pages with no usable recipe

### archive-captcha

- URL: https://archive.ph/FtO74
- Recipe: /r/154
- Body: Import::Fetch.call, 2026-12-12T09:53:44-08:00
- Why: archive.ph answers 200 with a CAPTCHA. Eight of the cookbook's links are archive.ph or archive.is.
- Notes for the judge: A CAPTCHA page; no recipe.

### alton-home-page

- URL: https://altonbrown.com/
- Cookbook link: https://altonbrown.com/recipes/yorkshire-pudding/
- Recipe: /r/306
- Body: Import::Fetch.call, 2026-12-12T09:54:03-08:00
- Why: A dead recipe link that redirects to a home page with recipe titles on it.
- Notes for the judge: The recipe's link redirects to the site's home page, which lists recipe titles only.

### sk-404

- URL: https://smittenkitchen.com/2012/09/no-such-recipe-here/
- Body: curl, earlier session (p11.html)
- Why: Import::Fetch fails on the 404 status, so this reaches the model only as HTML posted by the Shortcut from Safari. The body is the earlier curl fetch; the URL is one that answers this page today.
- Notes for the judge: Smitten Kitchen's not-found page, with its sidebar of popular recipe titles.

### poy-winter-roundup

- URL: https://pinchofyum.com/best-healthy-winter-recipes
- Body: Import::Fetch.call, 2026-12-12T09:56:08-08:00
- Why: A short roundup post.
- Notes for the judge: A roundup of twelve recipes, each a title, a blurb and a link; none is written out.

### poy-freezer-roundup

- URL: https://pinchofyum.com/freezer-meals
- Body: Import::Fetch.call, 2026-12-12T09:56:09-08:00
- Why: A long roundup (40,000 characters) with per-recipe freezer notes, including a recipe that's also in the set.
- Notes for the judge: A roundup of 22 freezer meals with freezing and reheating notes for each; none is a complete recipe. One is the spicy peanut soup in this set.

### poy-pasta-category

- URL: https://pinchofyum.com/recipes/pasta
- Body: Import::Fetch.call, 2026-12-12T09:56:09-08:00
- Why: A category page.
- Notes for the judge: A category archive: recipe titles and links.

### youtube-empty-text

- URL: https://youtu.be/Uk6jvfqFf-U
- Recipe: /r/366
- Body: Import::Fetch.call, 2026-12-12T09:54:15-08:00
- Why: The cookbook's own YouTube link. YouTube's server-rendered page cleans to empty text, so this tests an empty extraction rather than a video page.
- Notes for the judge: A YouTube page that Import::Page cleans to no text at all; the recipe is in the video.

### ba-bing-video-only

- URL: https://www.bonappetit.com/recipe/bing-bread
- Recipe: /r/249
- Body: Import::Fetch.call, 2026-12-12T09:53:53-08:00 (copy of ba-bing-bread); constructed: recipe block, ingredient list and steps removed; a pointer to a video in their place
- Why: No real page in the set is a video page with real descriptive text, so this is the Bing Bread page with its recipe block, ingredient list and steps removed and a pointer to a video in their place.
- Notes for the judge: The page describes bing bread and points to a video, but its ingredient list, steps and recipe block are gone: no recipe is written out, so the correct output is no recipe.

### ba-mochi-paywall-cut

- URL: https://www.bonappetit.com/recipe/coconut-peanut-mochi-balls
- Recipe: /r/322
- Body: Import::Fetch.call, 2026-12-12T09:54:04-08:00; constructed: cut after step 1 with a subscribe prompt; recipe block and recipe notes removed
- Why: No real page in the set cuts its recipe off, so this is a real Bon Appétit page cut after step 1, block removed, as a paywall would leave it.
- Notes for the judge: The page was cut after its first step, with a subscribe prompt where the rest was, and its recipe block removed. It is a partial recipe: the correct output is no recipe.

## Recipes the owner hasn't formatted

### sk-veselka-cabbage-soup

- URL: https://smittenkitchen.com/2008/11/veselkas-cabbage-soup/
- Recipe: /r/379
- Body: Import::Fetch.call, 2026-12-12T09:54:27-08:00
- Why: A 2008 post with the recipe as plain paragraphs and 176 comments; the owner keeps it as prose.
- Target: Veselka's Cabbage Soup
- Source to follow: page text
- Expected section: Soup
- Quantity recall reads 12 ingredient lines from the page text between two anchor lines

### sk-sheet-pan-meatballs

- URL: https://smittenkitchen.com/2018/01/sheet-pan-meatballs-with-crispy-turmeric-chickpeas/
- Recipe: /r/399
- Body: Import::Fetch.call, 2026-12-12T09:54:32-08:00
- Why: Kept as prose under the name Turkey Hallal in Classics, so its section label is the owner's own filing, not the obvious one.
- Target: Sheet Pan Meatballs with Crispy Turmeric Chickpeas
- Source to follow: page text
- Expected section: Classics
- Quantity recall reads 23 ingredient lines from the the page recipe card (Jetpack microdata)

### gk-avgolemono

- URL: https://girlandthekitchen.com/avgolemono-soup-greek-chicken-soup-lemon/
- Recipe: /r/48
- Body: Import::Fetch.call, 2026-12-12T09:53:32-08:00
- Why: A blog post with a recipe card and 98 comments; the owner keeps it as prose.
- Target: Avgolemono (Greek Lemon Chicken Soup)
- Source to follow: page text (it agrees with the block)
- Expected section: Soup
- Quantity recall reads 11 ingredient lines from the recipe block
