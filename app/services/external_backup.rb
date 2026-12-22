# Copia fuera de la máquina del backup local (ver db:backup): un pendrive o una
# carpeta de Google Drive/OneDrive.
class ExternalBackup
  Record = Data.define(:copied_at, :failed_at, :error, :files)

  # nil si se puede escribir en la carpeta; si no, el motivo.
  def self.problem_with(folder)
    return "escribí la ruta completa, por ejemplo E:\\Multicarnes" unless Pathname.new(folder).absolute?

    Tempfile.create("multicarnes", folder) { }
    nil
  rescue SystemCallError => e
    reason_for(e)
  end

  # Resultado de la última copia en la carpeta configurada. nil si todavía no hubo ninguna.
  def self.last
    record_for(AppSetting[:external_backup_dir])
  end

  # Un pendrive desconectado es normal y no puede impedir que la aplicación abra:
  # el error queda anotado para mostrarlo en Configuración.
  def self.copy(snapshot, keep:)
    folder = AppSetting[:external_backup_dir]
    return if folder.blank?

    last = record_for(folder) || Record.new(copied_at: nil, failed_at: nil, error: nil, files: [])
    begin
      copy_file(snapshot, folder)
      files = rotate(folder, last.files | [ File.basename(snapshot) ], keep)
      save(folder, last.with(copied_at: Time.current, error: nil, files: files))
    rescue StandardError => e
      save(folder, last.with(failed_at: Time.current, error: reason_for(e)))
    end
  end

  class << self
    private

    # Con otro nombre hasta terminar, para que una copia cortada no parezca buena.
    def copy_file(snapshot, folder)
      partial = File.join(folder, "multicarnes-copia-en-curso.tmp")
      FileUtils.cp(snapshot, partial)
      File.rename(partial, File.join(folder, File.basename(snapshot)))
    ensure
      FileUtils.rm_f(partial)
    end

    # Borra solo archivos anotados por esta instalación: en la carpeta puede haber
    # copias de otra PC con el mismo formato de nombre. Los que no están a la vista
    # siguen anotados, porque se pueden alternar dos pendrives en la misma letra.
    def rotate(folder, files, keep)
      present = files.select { |name| File.exist?(File.join(folder, name)) }
      old = present[0...-keep] || []
      FileUtils.rm_f(old.map { |name| File.join(folder, name) })
      files - old.reject { |name| File.exist?(File.join(folder, name)) }
    end

    def record_for(folder)
      row = records[folder]
      return unless row

      Record.new(copied_at: row["copied_at"]&.in_time_zone, failed_at: row["failed_at"]&.in_time_zone,
                 error: row["error"], files: row["files"])
    end

    def save(folder, record)
      AppSetting[:external_backups] = records.merge(folder => record.to_h).to_json
      record
    end

    # { carpeta => resultado }: al cambiar de carpeta, el estado de la anterior no se mezcla.
    def records
      JSON.parse(AppSetting[:external_backups] || "{}")
    end

    def reason_for(error)
      case error
      when Errno::ENOENT, Errno::ENOTDIR then "la carpeta no existe o el disco no está conectado"
      when Errno::EACCES, Errno::EPERM, Errno::EROFS then "no hay permiso para escribir en la carpeta"
      when Errno::ENOSPC then "no queda espacio en el disco"
      else "error inesperado (#{error.class})"
      end
    end
  end
end
