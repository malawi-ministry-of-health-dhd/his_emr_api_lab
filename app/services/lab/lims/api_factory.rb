# frozen_string_literal: true

module Lab
  module Lims
    ##
    # Creates LIMS Apis based on current configuration
    module ApiFactory
      ##
      # Creates the Api for one NLIMS target (see Lab::Lims::Config.targets).
      # Defaults to the master target.
      def self.create_api(target: Lab::Lims::Config::MASTER_TARGET)
        return Lab::Lims::Api::BlackholeApi.new(target:) if Rails.env.casecmp?('test')

        case Lab::Lims::Config.preferred_api
        when /rest/i then Lab::Lims::Api::RestApi.new(Lab::Lims::Config.target(target), target:)
        when /couchdb/
          unless target.to_s == Lab::Lims::Config::MASTER_TARGET
            raise "The couchdb lims_api supports only the #{Lab::Lims::Config::MASTER_TARGET} target, not #{target}"
          end

          Lab::Lims::Api::CouchdbApi.new(config: Lab::Lims::Config.couchdb_api)
        else raise "Invalid lims_api configuration: #{Lab::Lims::Config.preferred_api}"
        end
      end

      ##
      # One Api per configured NLIMS target, master first.
      def self.create_apis
        target_names.map { |target| create_api(target:) }
      end

      ##
      # Configured NLIMS target names, master first. Only the rest lims_api
      # supports more than one target.
      def self.target_names
        return [Lab::Lims::Config::MASTER_TARGET] if Rails.env.casecmp?('test')
        return [Lab::Lims::Config::MASTER_TARGET] unless Lab::Lims::Config.preferred_api.to_s.match?(/rest/i)

        Lab::Lims::Config.target_names
      end
    end
  end
end
