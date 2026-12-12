class StyleguideController < ApplicationController

  def show
    recipes = Current.cookbook.recipes.kept.bases_only.includes(:variants).to_a
    @samples = [
      recipes.find { it.favorite? && it.variants.any? },
      recipes.find { !it.favorite? && it.link.present? }
    ].compact
    @trials = Current.cookbook.recipes.trial.includes(:variants).abc.first(2).presence || @samples.last(1)
    @imports = Current.cookbook.imports.unfinished.first(2).presence ||
      [Import.new(url: 'https://smittenkitchen.com/2012/09/baked-orzo/', state: 'pending', updated_at: Time.current),
       Import.new(url: 'https://www.seriouseats.com/black-bean-burgers', state: 'failed')]
  end

end
