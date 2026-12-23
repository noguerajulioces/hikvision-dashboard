require "test_helper"
require "minitest/mock"

class DefaultPasswordTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(email: "admin@multicarnes.com", name: "Multicarnes", password: "123456", active: true,
                         roles: [ Role.create!(name: "Admin") ])
  end

  test "every page leads to the password form until the default password changes" do
    log_in "123456"

    get payrolls_url
    assert_redirected_to edit_user_path(@user)
    get edit_user_url(@user)
    assert_select "h2", "Cambiá tu contraseña para empezar"

    change_password "clave-nueva"
    get payrolls_url
    assert_response :success

    delete destroy_user_session_url
    log_in "clave-nueva"
    get payrolls_url
    assert_response :success
  end

  test "the forced change explains why a password is rejected" do
    log_in "123456"

    {
      [ "123456", "123456" ] => "Elegí una contraseña distinta de la predeterminada.",
      [ "", "" ] => "La contraseña no puede quedar en blanco.",
      [ "corta", "corta" ] => "La contraseña debe tener al menos 6 caracteres.",
      [ "clave-nueva", "clave-otra" ] => "La confirmación no coincide con la contraseña."
    }.each do |(password, confirmation), message|
      patch user_url(@user), params: { user: { password: password, password_confirmation: confirmation } }
      assert_response :unprocessable_entity
      assert_select "li", message
      assert_select "h2", "Cambiá tu contraseña para empezar"
    end

    get payrolls_url
    assert_redirected_to edit_user_path(@user)
  end

  test "a session restored by the remember-me cookie is checked too" do
    log_in "123456", remember_me: "1"
    cookies.delete Rails.application.config.session_options[:key]

    get payrolls_url
    assert_redirected_to edit_user_path(@user)
  end

  test "a blank password leaves the current one" do
    @user.update!(password: "clave-propia")
    log_in "clave-propia"

    patch user_url(@user), params: { user: { name: "Otro nombre", password: "", password_confirmation: "" } }

    assert_equal "Otro nombre", @user.reload.name
    assert @user.valid_password?("clave-propia")
  end

  # Each comparison costs ~220 ms in production.
  test "the password is compared once per session, not on every request" do
    log_in "123456"
    comparisons = 0
    compare = Devise::Encryptor.method(:compare)

    Devise::Encryptor.stub(:compare, ->(*args) { comparisons += 1; compare.call(*args) }) do
      3.times { get payrolls_url }
    end

    assert_equal 1, comparisons
  end

  private

  def log_in(password, **options)
    post user_session_url, params: { user: { email: @user.email, password: password, **options } }
    assert_response :see_other
  end

  def change_password(password)
    patch user_url(@user), params: { user: { password: password, password_confirmation: password } }
    assert_redirected_to users_path
  end
end
