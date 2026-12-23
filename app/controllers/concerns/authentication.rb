module Authentication
  extend ActiveSupport::Concern

  included do
    class_attribute :import_token_actions, default: []
    # Both ahead of the CSRF check, which would otherwise answer a signed-out
    # request with a 422 before either could say it needs signing in
    prepend_before_action :authenticate_by_token, if: :bearer_request?
    prepend_before_action :authenticate, unless: :bearer_request?
  end

  class_methods do
    # The actions an import token may call, and the only place a request
    # skips CSRF: a bearer request carries no cookie the browser chose to send.
    def allow_import_token(*actions)
      self.import_token_actions = actions.map(&:to_s)
      # One condition, not only: plus if:. A skip with both runs the check
      # unless either holds, which would skip it for every create.
      skip_forgery_protection if: :import_token_action?
    end
  end

  private

  def authenticate
    if user = User.find_by(id: cookies.encrypted[:user_id])
      Current.user = user
    elsif json_request?
      unauthorized
    else
      request_login
    end
  end

  # Token only, and closed on any doubt: a blank, malformed or unknown token
  # is a 401, never a fall back to the cookie. Found through the unique index
  # rather than compared in constant time: the tokens are 24 random base58
  # characters, too many to guess one a lookup's timing at a time.
  def authenticate_by_token
    token = request.authorization.to_s[/\ABearer ([1-9A-HJ-NP-Za-km-z]{24})\z/, 1]
    user  = User.find_by(import_token: token) if token && import_token_action?
    if user
      Current.user = user
    else
      unauthorized
    end
  end

  def bearer_request?
    request.authorization.to_s.match?(/\ABearer\b/i)
  end

  def import_token_action?
    bearer_request? && import_token_actions.include?(action_name)
  end

  # By the body as well as Accept: a Shortcut sends JSON and may accept */*
  def json_request?
    request.format.json? || request.media_type == Mime[:json].to_s
  end

  # Where a signed-out page request goes; a controller may override it
  def request_login
    redirect_to login_url
  end

  def token_authenticated?
    bearer_request? && Current.user.present?
  end

  def unauthorized
    response.headers['WWW-Authenticate'] = 'Bearer'
    head :unauthorized
  end

end
