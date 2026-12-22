module Admin
  class SettingsController < ApplicationController
    before_action :load_settings

    def show
    end

    def update
      values = setting_params.to_h.to_h { |key, value| [ key.to_sym, clean(key, value) ] }

      # Solo al cambiarla: con el pendrive desconectado se tiene que poder guardar lo demás.
      folder = values[:external_backup_dir]
      if folder.present? && folder != @settings[:external_backup_dir]
        @external_backup_problem = ExternalBackup.problem_with(folder)
      end

      if @external_backup_problem
        @settings.merge!(values)
        flash.now[:alert] = "No se guardaron los cambios: revisá la carpeta de copia externa."
        return render :show, status: :unprocessable_entity
      end

      ActiveRecord::Base.transaction do
        values.each do |key, value|
          # Upsert WITHOUT running model validations, matching the original intent.
          # AppSetting defines a class-level method_missing + respond_to_missing?
          # that returns true for everything, which corrupts ActiveRecord's
          # validation introspection (the uniqueness check builds an invalid query).
          # update_column / insert both skip validations and callbacks, and are
          # database-agnostic (the previous raw INSERT used NOW(), unsupported by SQLite).
          setting = AppSetting.find_by(key: key.to_s)
          if setting
            setting.update_column(:value, value)
          else
            now = Time.current
            AppSetting.insert({ key: key.to_s, value: value, created_at: now, updated_at: now })
          end
        end
      end

      redirect_to admin_settings_path, notice: "Configuraciones actualizadas correctamente."
    end

    private

    def load_settings
      @keys = %i[
        hourly_rate
        overtime_rate
        margin_of_tolerance
        lunch_hours
        hr_manager_name
        hr_manager_title
        admin_manager_name
        admin_manager_title
        external_backup_dir
      ]

      @settings = @keys.index_with { |key| AppSetting[key] }
    end

    def clean(key, value)
      case key
      when "hourly_rate", "overtime_rate" then value.gsub(".", "")
      # Windows pone comillas al usar "Copiar como ruta de acceso".
      when "external_backup_dir" then value.strip.delete_prefix('"').delete_suffix('"')
      else value
      end
    end

    def setting_params
      params.require(:settings).permit(
        :hourly_rate, :overtime_rate,
        :margin_of_tolerance, :lunch_hours,
        :hr_manager_name, :hr_manager_title,
        :admin_manager_name, :admin_manager_title,
        :external_backup_dir
      )
    end
  end
end
