class RecipesController < ApplicationController

  IndexSection = Data.define(:dom_id, :name, :hue_class, :recipes) do
    def count = recipes.sum { 1 + it.variants.size }
  end

  def index
    sections = Current.cookbook.sections.by_position.includes(recipes: :variants).to_a
    @sections = sections.each_with_index.map do |section, i|
      IndexSection.new("section-#{section.id}", section.name, Section.hue_class_for(i), section.recipes.select { it.parent_id.nil? }.sort_by(&:name))
    end

    uncategorized = Current.cookbook.recipes.kept.where(section: nil).bases_only.includes(:variants).abc.to_a
    @sections << IndexSection.new('section-uncategorized', 'Uncategorized', Section.uncategorized_hue_class(Current.cookbook), uncategorized) if uncategorized.any?

    @trials = Current.cookbook.recipes.trial.includes(:variants).abc.to_a
    @imports = Current.cookbook.imports.unfinished.order(:created_at).to_a
  end

  def show
    @recipe = Current.cookbook.recipes.find params[:id]
  end

  def edit
    @recipe = Current.cookbook.recipes.find params[:id]
  end

  def new
    @recipe = Recipe.new
  end

  def create
    @recipe = Current.cookbook.recipes.build recipe_params
    if @recipe.save
      redirect_to root_url, notice: 'Recipe created'
    else
      render :new, status: :unprocessable_content
    end
  end

  def update
    @recipe = Current.cookbook.recipes.find params[:id]
    if @recipe.update(recipe_params)
      redirect_to @recipe, notice: 'Recipe updated'
    else
      render :edit, status: :unprocessable_content
    end
  end

  def keep
    recipe = Current.cookbook.recipes.find params[:id]
    section = Current.cookbook.sections.find params[:section_id] if params[:section_id].present?
    if recipe.keep(section)
      redirect_to recipe, notice: "Kept in #{section&.name || 'Uncategorized'}", status: :see_other
    elsif recipe.errors.of_kind?(:base, :stale)
      redirect_to recipe, notice: 'Already kept', status: :see_other
    else
      redirect_to recipe, alert: recipe.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def discard
    recipe = Current.cookbook.recipes.find params[:id]
    if recipe.discard
      redirect_to root_url, notice: "Discarded #{recipe.name}", status: :see_other
    else
      redirect_to recipe, notice: 'Already kept, so not discarded', status: :see_other
    end
  end

  def destroy
    recipe = Current.cookbook.recipes.find params[:id]
    recipe.destroy!
    redirect_to root_url, notice: "Deleted #{recipe.display_name}", status: :see_other
  end

  protected

  def recipe_params
    permitted = params.fetch(:recipe, {}).permit(:name, :link, :instructions, :section_id, :parent_id, :kid_status, :photo, :remove_photo, :book_name, :book_page)
    # A blank select means none, but only for fields the form sent: a trial's
    # form has no section, and a stale one mustn't clear the section Keep set
    %i[section_id parent_id kid_status book_page].each do |key|
      permitted[key] = nil if permitted.key?(key) && permitted[key].blank?
    end
    permitted
  end

  private

  # A shared /r link opens the public page. A trial has none, and gets the
  # same login redirect as an id that doesn't exist.
  def request_login
    if action_name == 'show' && recipe = Recipe.kept.find_by(id: params[:id])
      redirect_to public_recipe_url(recipe)
    else
      super
    end
  end

end
