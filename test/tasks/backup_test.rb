require "test_helper"
require "rake"

class BackupTest < ActiveSupport::TestCase
  # VACUUM INTO cannot run inside a transaction.
  self.use_transactional_tests = false

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("db:backup")
    @dir = Dir.mktmpdir
    # Brackets are wildcards for Dir.glob, like the backslashes of a Windows path.
    @data_dir = File.join(@dir, "Datos [José]")
    @external = File.join(@dir, "Mi unidad", "Copias de Nómina")
    FileUtils.mkdir_p([ @data_dir, @external ])
  end

  teardown do
    AppSetting.delete_all
    FileUtils.chmod_R(0o755, @dir)
    FileUtils.rm_rf(@dir)
  end

  test "without an external folder only the local snapshot is written" do
    backup

    assert_equal 1, local_snapshots.size
    assert_empty Dir.children(@external)
  end

  test "each snapshot is copied to the external folder" do
    AppSetting[:external_backup_dir] = @external
    backup

    assert_equal local_snapshots, Dir.children(@external)
    copy = SQLite3::Database.new(File.join(@external, local_snapshots.first))
    assert_equal User.count, copy.get_first_value("SELECT COUNT(*) FROM users")
    assert_in_delta Time.current, ExternalBackup.last.copied_at, 60
    assert_nil ExternalBackup.last.error
  ensure
    copy&.close
  end

  test "both folders keep the newest snapshots and the external one keeps files it did not create" do
    foreign = [ "production-20200101-000000.sqlite3", "production-contador.sqlite3", "fotos.zip" ]
    foreign.each { |name| File.write(File.join(@external, name), "ajeno") }
    AppSetting[:external_backup_dir] = @external

    names = 4.times.map { |n| backup(at: Time.zone.local(2026, 12, 1 + n), keep: 2) && local_snapshots.last }

    assert_equal names.last(2), local_snapshots
    assert_equal (foreign + names.last(2)).sort, Dir.children(@external).sort
  end

  test "a missing external folder is recorded and does not fail the backup" do
    AppSetting[:external_backup_dir] = @external
    backup
    copied_at = ExternalBackup.last.copied_at
    FileUtils.rm_rf(@external)

    backup(at: 1.day.from_now)

    assert_equal 2, local_snapshots.size
    assert_not File.exist?(@external)
    assert_match "no existe", ExternalBackup.last.error
    assert_equal copied_at, ExternalBackup.last.copied_at
  end

  test "an unwritable external folder is recorded and does not fail the backup" do
    AppSetting[:external_backup_dir] = @external
    FileUtils.chmod(0o555, @external)

    backup

    assert_equal 1, local_snapshots.size
    assert_match "permiso", ExternalBackup.last.error
  end

  test "a database without the settings table is still backed up" do
    connection = ActiveRecord::Base.connection
    connection.rename_table :app_settings, :old_app_settings
    backup

    assert_equal 1, local_snapshots.size
  ensure
    connection.rename_table :old_app_settings, :app_settings
  end

  private

  def backup(at: Time.current, keep: 10)
    env = { "MULTICARNES_DATA_DIR" => @data_dir, "BACKUP_KEEP" => keep.to_s }
    previous = env.to_h { |key, _| [ key, ENV[key] ] }
    ENV.update(env)
    Rake::Task["db:backup"].reenable
    travel_to(at) { capture_io { Rake::Task["db:backup"].invoke } }
  ensure
    ENV.update(previous)
  end

  def local_snapshots
    Dir.children(File.join(@data_dir, "backups")).sort
  end
end
