class Public::RecipesController < ApplicationController
  skip_before_action :authenticate

  def show
    @recipe = Recipe.kept.find params[:id]
  end

end
