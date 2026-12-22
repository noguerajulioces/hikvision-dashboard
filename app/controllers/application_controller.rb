class ApplicationController < ActionController::Base
  DEFAULT_PASSWORD = "123456".freeze

  before_action :authenticate_user!
  before_action :require_password_change, unless: :devise_controller?
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  private

  # El seed crea el admin con una clave conocida: obligar a cambiarla al ingresar.
  def require_password_change
    return unless user_signed_in? && default_password?

    redirect_to edit_user_path(current_user), alert: "Por seguridad, cambiá la contraseña predeterminada para continuar."
  end

  # Comparar la clave tarda ~220 ms (bcrypt), así que el resultado queda en la sesión.
  # El salt cambia con cada cambio de clave y con cada usuario, y obliga a comparar de nuevo.
  def default_password?
    salt, result = session[:default_password_check]
    return result if salt == current_user.authenticatable_salt

    current_user.valid_password?(DEFAULT_PASSWORD).tap do |default|
      session[:default_password_check] = [ current_user.authenticatable_salt, default ]
    end
  end
end
