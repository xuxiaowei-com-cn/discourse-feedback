# frozen_string_literal: true

module ::DiscourseFeedback
  class Engine < ::Rails::Engine
    engine_name PLUGIN_NAME
    isolate_namespace DiscourseFeedback
    config.autoload_paths << File.join(config.root, "lib")
  end
end
