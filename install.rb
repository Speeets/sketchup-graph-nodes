# frozen_string_literal: true

# Установка GraphNodes без копирования папки.
#
# Запуск из Ruby Console SketchUp:
#   load 'D:/test/gn_nodes/install.rb'       # поставить бутстрап в Plugins
#   GN::Install.uninstall                   # убрать бутстрап
#   GN::Install.status                      # проверить установку
#
# Бутстрап — один маленький .rb в папке Plugins, который грузит
# D:/test/gn_nodes/gn_nodes.rb. Исходники остаются здесь, SketchUp
# подхватывает их после перезапуска.

module GN
  module Install
    SOURCE   = File.expand_path('gn_nodes.rb', __dir__)
    BOOTSTRAP_NAME = 'graph_nodes_loader.rb'

    def self.plugins_dir
      Sketchup.find_support_file('Plugins')
    end

    def self.install
      dir = plugins_dir
      raise 'папка Plugins не найдена' if dir.nil? || !Dir.exist?(dir)
      raise "не найден исходник: #{SOURCE}" unless File.exist?(SOURCE)

      path = File.join(dir, BOOTSTRAP_NAME)
      File.binwrite(path, <<~RUBY)
        # GraphNodes — бутстрап. Исходники: #{SOURCE}
        # Удаление: GN::Install.uninstall (после загрузки install.rb)
        begin
          load '#{SOURCE.gsub('\\', '/')}'
        rescue StandardError => e
          UI.messagebox("GraphNodes не загрузился: #{e.message}") if defined?(UI)
        end
      RUBY
      { action: 'install', bootstrap: path, source: SOURCE }
    end

    def self.uninstall
      path = File.join(plugins_dir.to_s, BOOTSTRAP_NAME)
      existed = File.exist?(path)
      File.delete(path) if existed
      { action: 'uninstall', bootstrap: path, existed: existed }
    end

    def self.status
      path = File.join(plugins_dir.to_s, BOOTSTRAP_NAME)
      { plugins_dir: plugins_dir, bootstrap: path, installed: File.exist?(path), source_exists: File.exist?(SOURCE) }
    end
  end
end

mode = defined?($_gn_install_mode) ? $_gn_install_mode : (ARGV[0] rescue nil)
# Второй аргумент load(path, wrap) — не режим: для uninstall вызывается явный
# GN::Install.uninstall, а переменная оставлена для обратной совместимости.
result = (mode.to_s == 'uninstall') ? GN::Install.uninstall : GN::Install.install
puts "GraphNodes install: #{result.inspect}"
GN::Install.status.each { |key, value| puts "  #{key}: #{value}" }
