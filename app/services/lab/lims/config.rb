# frozen_string_literal: true

module Lab
  module Lims
    ##
    # Load LIMS' configuration files
    module Config
      # TODO: Replace this maybe with `Rails.application.configuration.lab.lims`
      # so that we do not have to directly mess with configuration files.

      class ConfigNotFound < RuntimeError; end
      class InvalidConfig < RuntimeError; end

      # Name of the master NLIMS target. Orders pushed before multi-target
      # support were all pushed to master, so their mappings carry this name.
      MASTER_TARGET = 'master'

      class << self
        def preferred_api
          emr_api_application('lims_api')
        end

        ##
        # Returns LIMS' couchdb configuration file for the current environment (Rails.env)
        def couchdb
          config_path = begin
            find_config_path('couchdb.yml')
          rescue ConfigNotFound => e
            Rails.logger.error("Failed to find default LIMS couchdb config: #{e.message}")
            find_config_path('couchdb-lims.yml') # This can be placed in HIS-EMR-API/config
          end

          Rails.logger.debug("Using LIMS couchdb config: #{config_path}")

          YAML.load_file(config_path)[Rails.env]
        end

        def rest_api
          @rest_api ||= {
            protocol: emr_api_application('lims_protocol', 'http'),
            host: emr_api_application('lims_host'),
            port: emr_api_application('lims_port'),
            username: emr_api_application('lims_username'),
            password: emr_api_application('lims_password')
          }
        end

        ##
        # NLIMS instances orders are pushed to and pulled from, as
        # { name => rest_api-style config }. Master comes first.
        #
        # Configured with `lims_targets` (one entry must be named `master`):
        #
        #   lims_targets:
        #     master: { protocol: http, host: nlims.example, port: 3009, username: u, password: p }
        #     lab: { protocol: http, host: 10.0.0.13, port: 3009, username: u, password: p }
        #
        # Without `lims_targets`, the single NLIMS in lims_host, lims_port, ...
        # is the master target, as before.
        def targets
          @targets ||= begin
            raw = emr_api_application_settings['lims_targets']
            raw.blank? ? { MASTER_TARGET => rest_api } : parse_targets(raw)
          end
        end

        def target_names
          targets.keys
        end

        def target(name)
          targets.fetch(name.to_s) do
            raise ConfigNotFound, "Unknown LIMS target: #{name} (configured: #{target_names.join(', ')})"
          end
        end

        def updates_socket
          @updates_socket ||= {
            'url' => emr_api_application('lims_realtime_updates_url')
          }
        end

        def updates_poll_frequency
          30 # Seconds
        end

        def config_file_name
          # if nlims.yml exists return it, else return application.yml
          File.exist?(Rails.root.join('config', 'nlims.yml')) ? 'nlims.yml' : 'application.yml'
        end

        ##
        # Returns LIMS' application.yml configuration file
        def application
          @application ||= YAML.load_file(find_config_path(config_file_name))
        end

        ##
        # Returns LIMS' database.yml configuration file
        def database
          @database ||= YAML.load_file(find_config_path('database.yml'))
        end

        private

        def emr_api_application(param, fallback = nil)
          emr_api_application_settings.fetch(param) do
            raise ConfigNotFound, "Missing config param: #{param}" unless fallback

            fallback
          end
        end

        def emr_api_application_settings
          @emr_api_application ||= YAML.load_file(Rails.root.join('config', config_file_name))
        end

        def parse_targets(raw)
          raise InvalidConfig, 'lims_targets must be a map of target name => NLIMS settings' unless raw.is_a?(Hash)

          unless raw.key?(MASTER_TARGET)
            raise InvalidConfig, "lims_targets must include a target named '#{MASTER_TARGET}'"
          end

          # Master first: it is checked first and pulled from last (see PullWorker callers)
          names = [MASTER_TARGET, *(raw.keys.map(&:to_s) - [MASTER_TARGET])]
          names.to_h { |name| [name, parse_target(name, raw[name])] }
        end

        def parse_target(name, settings)
          raise InvalidConfig, "lims_targets.#{name} must be a map of NLIMS settings" unless settings.is_a?(Hash)

          settings = settings.transform_keys(&:to_s)
          %w[host port username password].each do |key|
            raise InvalidConfig, "lims_targets.#{name} is missing #{key}" if settings[key].blank?
          end

          {
            protocol: settings['protocol'].presence || 'http',
            host: settings['host'],
            port: settings['port'],
            username: settings['username'],
            password: settings['password']
          }
        end

        ##
        # Looks for a config file in various LIMS installation directories
        #
        # Returns: a path to a file found
        def find_config_path(filename)
          paths = [
            "#{Dir.home}/apps/nlims_controller/config/#{filename}",
            "/var/www/nlims_controller/config/#{filename}",
            Rails.root.parent.join("nlims_controller/config/#{filename}")
          ]

          paths = [Rails.root.join('config/lims-couchdb.yml'), *paths] if filename == 'couchdb.yml'

          paths.each do |path|
            Rails.logger.debug("Looking for LIMS couchdb config at: #{path}")
            return path if File.exist?(path)
          end

          raise ConfigNotFound, "Could not find a configuration file, checked: #{paths.join(':')}"
        end
      end
    end
  end
end
