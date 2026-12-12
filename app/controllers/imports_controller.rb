class ImportsController < ApplicationController

  # Ahead of the CSRF check, which would parse the body first. Percent-encoding
  # can triple a pasted page on the way in, so the model's limit is the real one.
  prepend_before_action :refuse_oversized_request, only: %i[create update]

  def new
    @import = Import.new(url: params[:url])
    @recipe = Recipe.new
    render 'recipes/new'
  end

  def create
    @import = Import.start(Current.cookbook, url: params.dig(:import, :url))
    if @import.errors.any?
      @recipe = Recipe.new
      render 'recipes/new', status: :unprocessable_content
    else
      redirect_to (@import.done? ? @import.recipe : @import), status: :see_other
    end
  end

  def show
    @import = Current.cookbook.imports.find params[:id]
    redirect_to @import.recipe if @import.done?
  end

  def update
    @import = Current.cookbook.imports.find params[:id]
    body = params.dig(:import, :body)
    if @import.restart(body: body.presence, refetch: body.blank?) || @import.done?
      redirect_to @import, status: :see_other
    else
      render :show, status: :unprocessable_content
    end
  end

  def destroy
    import = Current.cookbook.imports.unfinished.find params[:id]
    import.destroy!
    redirect_to root_url, notice: "Removed the import from #{helpers.link_host(import.url)}", status: :see_other
  end

  private

  def refuse_oversized_request
    head :content_too_large if request.content_length.to_i > Import::BODY_LIMIT * 3
  end

end
