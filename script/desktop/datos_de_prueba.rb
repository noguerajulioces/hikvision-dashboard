# Datos ficticios para probar la app instalada. Deja lista una nómina de 9 horas.
require "tempfile"

grupo = Group.first
{ hourly_rate: 15000, overtime_rate: 20000, lunch_hours: 1, margin_of_tolerance: 5 }.each { |clave, valor| AppSetting[clave] = valor }
empleado = Employee.create!(first_name: "Ana", last_name: "Prueba", document_number: "1234567", group: grupo, hire_date: Date.new(2025, 1, 1))
Schedule.create!(group: grupo, date: Date.new(2026, 6, 1), include_lunch: true,
                 expected_entry_time: Time.zone.local(2026, 6, 1, 7), expected_exit_time: Time.zone.local(2026, 6, 1, 17))

Tempfile.create("marcaciones.csv") do |csv|
  csv.write(<<~CSV)
    sName,sJobNo,sCard,Date,Time,IN/OUT,ReadID,EventMainCode,EventSubCode,AttendanceStatus,WearMask,SerialNo
    Ana,'1234567,'0,2026-06-01,07:00:00,IN,1,5,75,,,1
    Ana,'1234567,'0,2026-06-01,17:00:00,OUT,1,5,75,,,2
  CSV
  csv.flush
  EventImportService.new(csv.path).call
end

nomina = WorkHoursService.new(empleado.id, "2026-06-01", "2026-06-02", true).process_overtime
nomina.calculate_totals(true)
nomina.save!
abort "nómina incorrecta: #{nomina.total_hours_worked} horas" unless nomina.total_hours_worked == 9
puts "nomina=#{nomina.id} horas=#{nomina.total_hours_worked}"
