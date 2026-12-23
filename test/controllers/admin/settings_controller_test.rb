require "test_helper"

class Admin::SettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:one)
    @folder = Dir.mktmpdir("Copias de Nómina ")
    @snapshot = File.join(Dir.mktmpdir, "production-20261222-101500.sqlite3")
    File.write(@snapshot, "datos")
  end

  teardown do
    FileUtils.rm_rf([ @folder, File.dirname(@snapshot) ])
  end

  test "saves an external backup folder that exists, even pasted with quotes" do
    save external_backup_dir: %( "#{@folder}" )

    assert_redirected_to admin_settings_path
    assert_equal @folder, AppSetting[:external_backup_dir]
    assert_empty Dir.children(@folder)
    follow_redirect!
    assert_select "input[name='settings[external_backup_dir]'][value=?]", @folder
    assert_match "Todavía no se hizo ninguna copia", response.body
  end

  test "a mistyped folder is rejected on the spot and nothing is saved" do
    AppSetting[:hourly_rate] = 15000

    [ "#{@folder}x", "Copias" ].each do |typo|
      save external_backup_dir: typo, hourly_rate: "1.500.000"

      assert_response :unprocessable_entity
      assert_select "#external_backup_problem"
      assert_select "input[name='settings[external_backup_dir]'][value=?]", typo
      assert_select "input[name='settings[hourly_rate]'][value=?]", "1.500.000"
      assert_nil AppSetting[:external_backup_dir]
      assert_equal 15000, AppSetting[:hourly_rate]
    end
  end

  test "with the USB drive unplugged the other settings can still be saved" do
    save external_backup_dir: @folder
    FileUtils.rm_rf(@folder)

    save external_backup_dir: @folder, hourly_rate: "20.000"

    assert_redirected_to admin_settings_path
    assert_equal 20000, AppSetting[:hourly_rate]
  end

  test "a blank folder turns the external copy off" do
    save external_backup_dir: @folder
    save external_backup_dir: ""
    ExternalBackup.copy(@snapshot, keep: 10)

    assert_empty Dir.children(@folder)
  end

  test "shows when the last external copy succeeded and why the last attempt failed" do
    save external_backup_dir: @folder
    travel_to(Time.zone.local(2026, 12, 15, 10, 15)) { ExternalBackup.copy(@snapshot, keep: 10) }
    get admin_settings_url
    assert_select "#external_backup_status", /Última copia externa: 15\/12\/2026 10:15/

    FileUtils.rm_rf(@folder)
    travel_to(Time.zone.local(2026, 12, 22, 9, 30)) { ExternalBackup.copy(@snapshot, keep: 10) }
    get admin_settings_url
    assert_select "#external_backup_status", /falló el 22\/12\/2026 09:30.*no existe.*15\/12\/2026 10:15/m
  end

  private

  def save(**settings)
    put admin_settings_url, params: { settings: settings }
  end
end
