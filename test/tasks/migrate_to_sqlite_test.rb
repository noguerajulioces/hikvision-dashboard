require "test_helper"
require "rake"

# The real source is Postgres, which CI does not have. A SQLite source with bare
# "10:00:00" times and without the unique index has the same shape.
class MigrateToSqliteTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("data:migrate_to_sqlite")
    @test_db = ActiveRecord::Base.connection_db_config
    @dir = Dir.mktmpdir
    @source_path = File.join(@dir, "source.sqlite3")

    connect_to_new_database(@source_path)
    ActiveRecord::Base.connection.remove_index :events, name: "index_events_on_unique_punch"
    connect_to_new_database(File.join(@dir, "production.sqlite3"))

    @source = SQLite3::Database.new(@source_path)
    source_insert "devices", id: 1, name: "Reloj"
    source_insert "employees", id: 7, document_number: "1234567"
  end

  teardown do
    @source.close
    ActiveRecord::Base.establish_connection(@test_db)
    FileUtils.rm_rf(@dir)
  end

  test "re-importing a CSV whose punches were migrated adds nothing" do
    source_punch id: 1, s_job_no: "3489327", event_sub_code: 1, date: "2026-06-19", time: "22:54:34"
    source_punch id: 2, s_job_no: "3489327", event_sub_code: 1, date: "2026-06-20", time: "06:59:15"
    source_punch id: 3, s_job_no: "7138042", event_sub_code: 38, date: "2026-06-19", time: "16:43:52"
    source_punch id: 4, s_job_no: "", event_sub_code: 39, date: "2026-06-19", time: "16:44:53"
    migrate

    result = nil
    capture_io { result = EventImportService.new(file_fixture("sereno_events.csv").to_s).call }

    assert_equal 4, result[:skipped_duplicates]
    assert_equal 4, Event.count
  end

  test "migrated values are stored exactly as Active Record writes them" do
    source_punch id: 1, time: "10:00:00", processed: "t"
    source_insert "attendance_records", id: 1, employee_id: 7, device_id: 1, processed: "f",
                  entry_time: "2026-06-01 10:00:00.000000", exit_time: "2026-06-01 20:00:00.12"
    source_insert "overtime_records", id: 1, employee_id: 7, date: "2026-06-01", hours_worked: "1.50", compensation: "9"
    migrate

    event = Event.create!(date: "2026-06-01", time: "07:00:00", in_out: "IN", processed: true)
    assert_equal stored(event, :date, :time, :processed), stored(Event.find(1), :date, :time, :processed)

    record = AttendanceRecord.create!(employee_id: 7, device_id: 1, processed: false,
                                      entry_time: Time.utc(2026, 6, 1, 10), exit_time: Time.utc(2026, 6, 1, 20, 0, 0.12r))
    assert_equal stored(record, :entry_time, :exit_time, :processed), stored(AttendanceRecord.find(1), :entry_time, :exit_time, :processed)

    overtime = OvertimeRecord.create!(employee_id: 7, date: "2026-06-01", hours_worked: 1.5, compensation: 9)
    assert_equal stored(overtime, :date, :hours_worked, :compensation), stored(OvertimeRecord.find(1), :date, :hours_worked, :compensation)
  end

  test "a migrated attendance record is found by its entry time" do
    source_insert "attendance_records", id: 1, employee_id: 7, device_id: 1, entry_time: "2026-06-01 10:00:00.000000"
    migrate

    assert_equal 1, AttendanceRecord.find_or_initialize_by(employee_id: 7, entry_time: Time.utc(2026, 6, 1, 10)).id
  end

  test "duplicate punches keep the processed row, then the lowest id" do
    source_punch id: 1, time: "10:00:00", processed: 0
    source_punch id: 2, time: "10:00:00", processed: 1
    source_punch id: 3, time: "10:00:00", processed: 1
    source_punch id: 4, time: "20:00:00", processed: nil
    source_punch id: 5, time: "20:00:00", processed: 0
    source_punch id: 6, time: "20:00:00", processed: 0
    source_punch id: 7, time: "20:00:00", event_sub_code: 38
    source_punch id: 8, time: "12:00:00", s_job_no: nil
    source_punch id: 9, time: "12:00:00", s_job_no: nil

    output = migrate

    assert_equal [ 2, 5, 7, 8, 9 ], Event.unscoped.order(:id).ids
    assert_match(/events +source=9 +dropped=4 +dest=5 +OK/, output)
  end

  test "a failed run leaves the destination as it was" do
    source_insert "users", id: 1, email: "ana@example.com"
    source_insert "payroll_entries", id: 1, payroll_id: 99, recordable_type: "Incident", recordable_id: 1
    assert_raises(SystemExit) { migrate }
    assert_equal [ 0, 0 ], [ User.count, Employee.count ]

    @source.execute("DELETE FROM payroll_entries")
    migrate
    assert_equal [ 1, 1 ], [ User.count, Employee.count ]

    @source.execute("DROP TABLE app_settings")
    assert_raises(ActiveRecord::StatementInvalid) { migrate("FORCE" => "1") }
    assert_equal [ 1, 1 ], [ User.count, Employee.count ]
  end

  private

  def connect_to_new_database(path)
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: path)
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/schema.rb") }
  end

  def source_insert(table, **values)
    row = { created_at: "2026-06-01 10:00:00", updated_at: "2026-06-01 10:00:00" }.merge(values)
    @source.execute("INSERT INTO #{table} (#{row.keys.join(', ')}) VALUES (#{Array.new(row.size, '?').join(', ')})", row.values)
  end

  def source_punch(**values)
    source_insert "events", date: "2026-06-01", s_job_no: "1234567", event_sub_code: 75, in_out: "IN", processed: 1, **values
  end

  def migrate(env = {})
    env = { "SOURCE_DATABASE_URL" => "sqlite3:#{@source_path}", "FORCE" => nil }.merge(env)
    previous = env.to_h { |key, _| [ key, ENV[key] ] }
    ENV.update(env)
    Rake::Task["data:migrate_to_sqlite"].reenable
    capture_io { Rake::Task["data:migrate_to_sqlite"].invoke }.join
  ensure
    ENV.update(previous)
  end

  def stored(record, *columns)
    record.class.connection.select_rows(<<~SQL)
      SELECT #{columns.map { |column| "typeof(#{column}), quote(#{column})" }.join(', ')} FROM #{record.class.table_name} WHERE id = #{record.id}
    SQL
  end
end
