# Local backups for the desktop SQLite database.
#
# Uses SQLite's "VACUUM INTO", which produces a consistent copy even while the
# app is running (a plain file copy of a live WAL database can be corrupt).
#
# Usage:
#   bin/rails db:backup                 # -> <data dir>/backups/production-<timestamp>.sqlite3
#   BACKUP_DIR="E:/Multicarnes" bin/rails db:backup   # -> a chosen folder / USB drive
#
# The desktop window calls this at every start, before applying migrations, so
# there is always a pre-migration snapshot to roll back to. When Admin >
# Configuración has an external folder, the snapshot is also copied there.

namespace :db do
  desc "Create a consistent backup of the primary SQLite database (VACUUM INTO)"
  task backup: :environment do
    keep = Integer(ENV.fetch("BACKUP_KEEP", "10"))

    data_dir = ENV["MULTICARNES_DATA_DIR"] || Rails.root.join("storage").to_s
    backup_dir = ENV["BACKUP_DIR"] || File.join(data_dir, "backups")
    FileUtils.mkdir_p(backup_dir)

    # Avoid Date.now/Time.now ambiguity across zones: stamp in local wall time.
    stamp = Time.now.strftime("%Y%m%d-%H%M%S")
    target = File.join(backup_dir, "production-#{stamp}.sqlite3")

    # VACUUM INTO fails if the file already exists.
    FileUtils.rm_f(target)
    ActiveRecord::Base.connection.execute("VACUUM INTO #{ActiveRecord::Base.connection.quote(target)}")

    size_kb = (File.size(target) / 1024.0).round(1)
    puts "Backup written: #{target} (#{size_kb} KB)"

    # From here on nothing may fail the task: the desktop window does not open
    # when it exits non-zero.

    # Rotation: keep only the newest `keep` snapshots. `base:` because the
    # backslashes of a Windows path are escapes inside a glob pattern.
    snapshots = Dir.glob("production-*.sqlite3", base: backup_dir).sort
    (snapshots[0...-keep] || []).each do |old|
      path = File.join(backup_dir, old)
      FileUtils.rm_f(path)
      puts "Removed old backup: #{old}" unless File.exist?(path)
    end

    begin
      external = ExternalBackup.copy(target, keep: keep)
      puts "External copy: #{external.error || "OK"}" if external
    rescue StandardError => e
      # The settings live in the database, which may predate this version.
      puts "External copy skipped: #{e.class}: #{e.message}"
    ensure
      # Migrations run next in this same process and may change the table.
      AppSetting.reset_column_information
    end
  end
end
