require "test_helper"
require "minitest/mock"

class PayrollsControllerTest < ActionDispatch::IntegrationTest
  # Stands in for wkhtmltopdf, which CI does not have.
  FakeWkhtmltopdf = Struct.new(:html, :options) do
    def pdf_from_string(html, options)
      self.html = html
      self.options = options
      "%PDF-fake"
    end
  end

  setup do
    sign_in users(:one)
    @group = Group.create!(name: "Faena")
    @employee = Employee.create!(first_name: "Ana", last_name: "Peña", document_number: "1234567",
                                 group: @group, hire_date: Date.new(2025, 1, 1))
    @payroll = Payroll.create!(employee: @employee, start_date: Date.new(2026, 6, 1), end_date: Date.new(2026, 6, 2),
                               total_hours_worked: 9, total_overtime_hours: 0, total_payment: 135_000)

    Schedule.create!(group: @group, expected_entry_time: Time.zone.local(2026, 6, 1, 7),
                     expected_exit_time: Time.zone.local(2026, 6, 1, 17))
    add_day Time.zone.local(2026, 6, 1, 7, 3), Time.zone.local(2026, 6, 1, 17, 4)
    add_day Time.zone.local(2026, 6, 2, 6, 58), nil # no schedule for this date
  end

  test "the PDF shows a worked day that has no schedule, without the expected time" do
    rows = Nokogiri::HTML(render_pdf.html).css("tbody tr").map { |row| row.css("td")[1, 2].map { |cell| cell.text.squish } }

    assert_equal [ [ "06:58", "-" ], [ "07:03 (07:00)", "17:04 (17:00)" ] ], rows.sort
  end

  test "the PDF renders for an employee that an import created, with no group or hire date" do
    @employee.update!(group: nil, hire_date: nil)

    assert_match "1,234,567", render_pdf.html
  end

  test "the PDF opens inline, in portrait" do
    pdf = render_pdf

    assert_equal "application/pdf", response.media_type
    assert_match(/\Ainline;/, response.headers["Content-Disposition"])
    assert_equal "Portrait", pdf.options[:orientation]
  end

  test "the payroll page shows a worked day that has no schedule" do
    get payroll_url(@payroll)

    assert_response :success
    assert_match "06:58", response.body
  end

  private

  def add_day(entry_time, exit_time)
    record = AttendanceRecord.create!(employee: @employee, device: devices(:one), entry_time: entry_time, exit_time: exit_time)
    @payroll.payroll_entries.create!(recordable: record)
  end

  def render_pdf
    FakeWkhtmltopdf.new.tap do |pdf|
      WickedPdf.stub(:new, pdf) { get payroll_url(@payroll, format: :pdf) }
      assert_response :success
    end
  end
end
