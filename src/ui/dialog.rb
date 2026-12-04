# frozen_string_literal: true

# Окно редактора графа: UI::HtmlDialog + веб-холст (ui/graph_editor.html).
#
# Мост: JS вызывает sketchup.gn(JSON.stringify({id, cmd, args})), Ruby отвечает
# GNBridge.reply(<json>) с тем же id. Все вызовы идут через GN::UI::Api, то есть
# то же самое можно дёргать из консоли и из тестов без окна.

module GN
  module UI
    module Dialog
      UI_DIR = File.expand_path('../../../ui', __FILE__)
      HTML   = File.join(UI_DIR, 'graph_editor.html').freeze
      CALLBACK = 'gn'.freeze

      class << self
        def show(model: Sketchup.active_model)
          unless GN.main_thread?
            GN.defer { show(model: model) }
            return false
          end

          dialog = instance
          unless dialog
            dialog = build_dialog
            return false if dialog.nil?
          end
          dialog.bring_to_front if dialog.visible?
          dialog.show unless dialog.visible?
          push_boot(dialog)
          dialog
        end

        def close
          return false unless @dialog

          GN::Preview.unregister
          @dialog.close
          @dialog = nil
          true
        end

        def open?
          !@dialog.nil? && (@dialog.visible? rescue false)
        end

        # История последних команд из холста: по ней видно, что страница
        # загрузилась и мост живой, даже без визуального контроля.
        def commands
          (@history || []).dup
        end

        def client_errors
          (@errors || []).dup
        end

        # Отчёты холста о DOM (см. GNReport в app.js): единственный способ
        # увидеть содержимое CEF-окна, не глядя на него руками.
        def dom_reports
          (@dom_reports || []).dup
        end

        # Просит страницу сообщить текущее состояние холста. Ответ приходит
        # асинхронно через action_callback, поэтому читать dom_reports нужно
        # следующим вызовом, когда цикл событий SketchUp успеет его обработать.
        def probe(reason = 'probe')
          return false if @dialog.nil?

          execute("window.GNReport && GNReport(#{JSON.generate(reason)});")
        end

        # Вызов команды Api и отправка ответа в холст.
        def handle(payload_json)
          data = begin
            JSON.parse(payload_json.to_s)
          rescue StandardError => e
            { 'id' => nil, 'cmd' => nil, 'args' => {}, 'error' => "плохой JSON: #{e.message}" }
          end

          @history ||= []
          @history = @history.last(49)
          @history << { 'cmd' => data['cmd'], 'at' => Time.now.strftime('%H:%M:%S') }

          result = if data['error']
                     { 'ok' => false, 'message' => data['error'] }
                   elsif data['cmd'].to_s == 'client_error'
                     @errors ||= []
                     @errors = @errors.last(19)
                     @errors << (data['args'] || {})
                     { 'ok' => true, 'text' => "JS: #{(data['args'] || {})['message']}" }
                   elsif data['cmd'].to_s == 'hello'
                     # Страница спросила, кто по ту сторону моста: надёжнее,
                     # чем слать boot до окончания загрузки CEF.
                     { 'ok' => true, 'version' => GN::VERSION, 'su' => Sketchup.version.to_s,
                       'bridge' => CALLBACK, 'ui_dir' => UI_DIR, 'paths' => path_payload }
                   elsif data['cmd'].to_s == 'dom_report'
                     @dom_reports ||= []
                     @dom_reports = @dom_reports.last(9)
                     @dom_reports << (data['args'] || {}).merge('at' => Time.now.strftime('%H:%M:%S'))
                     { 'ok' => true }
                   else
                     GN::UI::Api.dispatch(data['cmd'].to_s, data['args'] || {})
                   end

          reply(data['id'], result)
          result
        end

        def reply(id, result)
          return if @dialog.nil? || id.nil?

          execute("GNBridge.reply(#{JSON.generate({ id: id, result: result })})")
        end

        private

        # Общий вывод в CEF: только из главного потока и с тихим логом ошибок,
        # иначе вызов из фонового потока (timer) может уронить SketchUp.
        def execute(script)
          return false if @dialog.nil?

          if GN.main_thread?
            @dialog.execute_script(script)
          else
            GN.defer { @dialog&.execute_script(script) }
          end
          true
        rescue StandardError => e
          GN.log("execute_script: #{e.message}")
          false
        end

        def instance
          return nil unless @dialog
          return nil if @dialog.respond_to?(:visible?) && !@dialog.visible? && @closed

          @dialog
        end

        def build_dialog
          # ::UI обязателен: внутри GN::UI простое UI::HtmlDialog разрешается в
          # несуществующий GN::UI::HtmlDialog.
          unless File.exist?(HTML)
            ::UI.messagebox("Не найден интерфейс редактора: #{HTML}")
            return nil
          end

          dialog = ::UI::HtmlDialog.new(
            dialog_title: 'GraphNodes — редактор графа',
            preferences_key: 'com.graphnodes.editor',
            scrollable: false,
            resizable: true,
            width: 1240,
            height: 820,
            min_width: 760,
            min_height: 520,
            style: ::UI::HtmlDialog::STYLE_DIALOG
          )
          dialog.set_file(HTML)
          dialog.add_action_callback(CALLBACK) { |_ctx, payload| handle(payload) }
          dialog.set_can_close do
            GN::Preview.unregister
            @closed = true
            @dialog = nil
            true
          end
          @dialog  = dialog
          @closed  = false
          dialog
        end

        def path_payload
          {
            'examples' => File.join(GN::ROOT, 'examples'),
            'exports'  => File.join(GN::ROOT, 'tmp', 'exports')
          }
        end

        def push_boot(dialog)
          payload = {
            'bridge' => CALLBACK,
            'version' => GN::VERSION,
            'su' => Sketchup.version.to_s,
            'ui_dir' => UI_DIR,
            'paths' => path_payload
          }
          execute("GNBridge.boot(#{JSON.generate(payload)});")
        rescue StandardError => e
          GN.log("boot: #{e.message}")
        end
      end
    end
  end
end
