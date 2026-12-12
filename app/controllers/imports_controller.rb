class ImportsController < ApplicationController

  before_action :refuse_oversized_form, only: %i[create update]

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
    if @import.restart(body: body.presence, refetch: body.blank?) || @import.errors.empty?
      redirect_to @import, status: :see_other
    else
      render :show, status: :unprocessable_content
    end
  end

  def destroy
    import = Current.cookbook.imports.find params[:id]
    if import.remove
      redirect_to root_url, notice: "Removed the import from #{helpers.link_host(import.url)}", status: :see_other
    else
      redirect_to import, notice: 'That import has moved on, so it stays', status: :see_other
    end
  end

  private

  # Rack refuses a form past its own limits (4 MB encoded) while Rails reads
  # the parameters for the log line, ahead of every callback and rescue_from.
  # Parsing first lets that answer as the model's limit does, after the
  # usual authentication. ImportRequestLimit turns away larger declared
  # lengths before any of this.
  def process_action(...)
    begin
      request.request_parameters
    rescue ActionController::BadRequest => e
      raise unless e.cause.is_a?(Rack::QueryParser::QueryLimitError) || (e.cause.is_a?(Rack::Multipart::Error) && e.cause.message.include?('limit'))
      @oversized_form = true
      request.request_parameters = {}
    end
    super
  end

  def refuse_oversized_form
    too_large if @oversized_form
  end

  def too_large
    message = "The page is larger than #{ActiveSupport::NumberHelper.number_to_human_size(Import::BODY_LIMIT)}."
    if action_name == 'update' && (@import = Current.cookbook.imports.find_by(id: params[:id]))
      @import.errors.add(:base, message)
      render :show, status: :unprocessable_content
    else
      @import = Import.new.tap { it.errors.add(:base, message) }
      @recipe = Recipe.new
      render 'recipes/new', status: :unprocessable_content
    end
  end

end
