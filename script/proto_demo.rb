# PROTOTIPO: datos ficticios para probar la app instalada. La clave llega por PROTO_PW.
require "csv"; require "tempfile"
g = Group.first
{ hourly_rate: 15000, overtime_rate: 20000, lunch_hours: 1, margin_of_tolerance: 5 }.each { |k, v| AppSetting[k] = v }
User.first.update!(password: ENV.fetch("PROTO_PW"))
e = Employee.create!(first_name: "Ana", last_name: "Prueba", document_number: "1234567", group: g, hire_date: Date.new(2025, 1, 1))
Schedule.create!(group: g, date: Date.new(2026, 6, 1), expected_entry_time: Time.zone.local(2026, 6, 1, 7), expected_exit_time: Time.zone.local(2026, 6, 1, 17), include_lunch: true)
Tempfile.create("m.csv") do |f|
  f.write("sName,sJobNo,sCard,Date,Time,IN/OUT,ReadID,EventMainCode,EventSubCode,AttendanceStatus,WearMask,SerialNo\nAna,'1234567,'0,2026-06-01,07:00:00,IN,1,5,75,,,1\nAna,'1234567,'0,2026-06-01,17:00:00,OUT,1,5,75,,,2\n")
  f.flush
  p EventImportService.new(f.path).call
end
n = WorkHoursService.new(e.id, "2026-06-01", "2026-06-02", true).process_overtime
n.calculate_totals(true); n.save!
abort "nomina incorrecta: #{n.total_hours_worked}" unless n.total_hours_worked == 9
puts "nomina=#{n.id} horas=#{n.total_hours_worked}"
