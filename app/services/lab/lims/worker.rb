# frozen_string_literal: true

require 'logger_multiplexor'

# require_relative 'api/couchdb_api'

module Lab
  module Lims
    ##
    # Pull/Push orders from/to the LIMS queue (Oops meant CouchDB).
    module Worker
      def self.start(start_date: nil, accession_numbers: [], patient_id: nil)
        User.current = Utils.lab_user

        # Eager load classes before forking to avoid autoloading issues in child processes
        Rails.application.eager_load! if defined?(Rails) && Rails.env.development?

        fork { start_push_worker(start_date: start_date, accession_numbers: accession_numbers, patient_id: patient_id) }
        fork { start_pull_worker(start_date: start_date, accession_numbers: accession_numbers, patient_id: patient_id) }
        fork { start_acknowledgement_worker(start_date: start_date, accession_numbers: accession_numbers, patient_id: patient_id) }
        fork { start_realtime_pull_worker(start_date: start_date, accession_numbers: accession_numbers, patient_id: patient_id) } if realtime_updates_enabled?

        Process.waitall
      end

      ##
      # Pushes orders to every NLIMS target. Each target gets its own process,
      # so an unreachable target doesn't hold up the others.
      def self.start_push_worker(start_date: nil, accession_numbers: [], patient_id: nil)
        each_target_in_own_process do |target|
          start_worker("push_worker#{target_suffix(target)}", accession_numbers: accession_numbers, patient_id: patient_id) do
            worker = PushWorker.new(lims_api(target), start_date: start_date, accession_numbers: accession_numbers,
                                                      patient_id: patient_id, target: target)

            worker.push_orders # (wait: true)
          end
        end
      end

      def self.start_acknowledgement_worker(start_date: nil, accession_numbers: [], patient_id: nil)
        each_target_in_own_process do |target|
          start_worker("acknowledgement_worker#{target_suffix(target)}", accession_numbers: accession_numbers,
                                                                         patient_id: patient_id) do
            worker = AcknowledgementWorker.new(lims_api(target), start_date: start_date, accession_numbers: accession_numbers,
                                                                 patient_id: patient_id, target: target)
            worker.push_acknowledgement
          end
        end
      end

      ##
      # Pulls updates from every NLIMS target, one target after the other in
      # this process, so no two pulls write to the same order at once. Local
      # targets (labs) go first: their results arrive there before master.
      def self.start_pull_worker(start_date: nil, accession_numbers: [], patient_id: nil)
        start_worker('pull_worker', accession_numbers: accession_numbers, patient_id: patient_id) do
          failed_targets = pull_order_targets.reject do |target|
            pull_orders_from(target, start_date:, accession_numbers:, patient_id:)
          end

          raise "Failed to pull orders from LIMS targets: #{failed_targets.join(', ')}" if failed_targets.any?
        end
      end

      ##
      # Returns false if the pull failed. A target that can't be reached is
      # skipped (not a failure): with several targets, waiting on every order's
      # request to an unreachable one would hold up the next pull from the others.
      def self.pull_orders_from(target, start_date:, accession_numbers:, patient_id:)
        api = lims_api(target)
        return true if skip_unreachable_target?(api)

        Rails.logger.info("Pulling orders from LIMS target #{target}")
        PullWorker.new(api, start_date:, accession_numbers:, patient_id:, target:).pull_orders
        true
      rescue StandardError => e
        Rails.logger.error("Failed to pull orders from LIMS target #{target}: #{e.class} - #{e.message}")
        false
      end

      ##
      # With several targets, a pull skips one that doesn't answer a ping
      # (Api::RestApi#reachable?, 5 s), instead of waiting on each order's
      # request to it. With a single target, nothing is skipped, as before.
      def self.skip_unreachable_target?(api)
        return false unless target_names.size > 1 && api.respond_to?(:reachable?)
        return false if api.reachable?

        Rails.logger.warn("Skipping pull from LIMS target #{api.target}: not reachable")
        true
      end

      def self.start_realtime_pull_worker(start_date: nil, accession_numbers: [], patient_id: nil)
        start_worker('realtime_pull_worker', accession_numbers: accession_numbers, patient_id: patient_id) do
          worker = PullWorker.new(Lims::Api::WsApi.new(Lab::Lims::Config.updates_socket), start_date: start_date, accession_numbers: accession_numbers, patient_id: patient_id)

          worker.pull_orders
        end
      end

      LOG_FILES_TO_KEEP = 5
      LOG_FILE_SIZE = 500.megabytes

      def self.start_worker(worker_name, accession_numbers: [], patient_id: nil)
        worker_name = create_file_name(worker_name, accession_numbers: accession_numbers, patient_id: patient_id)
        Rails.logger = LoggerMultiplexor.new(file_logger(worker_name), $stdout)
        ActiveRecord::Base.logger = Rails.logger
        Rails.logger.level = :debug

        File.open(log_path("#{worker_name}.lock"), File::RDWR | File::CREAT, 0o644) do |fout|
          unless fout.flock(File::LOCK_EX | File::LOCK_NB)
            Rails.logger.warn("Another process already holds lock #{worker_name} (#{fout.read}), exiting...")
            break
          end

          fout.write("Locked by process ##{Process.pid} under process group ##{Process.ppid} at #{Time.now}")
          fout.flush
          yield
        end
      end

      def self.file_logger(worker_name)
        Logger.new(log_path("#{worker_name}.log"), LOG_FILES_TO_KEEP, LOG_FILE_SIZE)
      end

      def self.create_file_name(worker_name, accession_numbers: [], patient_id: nil)
        accession_numbers = accession_numbers.nil? ? [] : accession_numbers
        accession_numbers = accession_numbers.map { |accession| accession.gsub(/[^a-zA-Z0-9]/, '') }.join('_')
        filename = "#{worker_name}"
        filename += "_#{accession_numbers}" unless accession_numbers.empty?
        filename += "_#{patient_id}" if patient_id
        filename
      end

      def self.log_path(filename)
        Lab::Lims::Utils::LIMS_LOG_PATH.join(filename)
      end

      def self.realtime_updates_enabled?
        Lims::Config.updates_socket.key?('url')
      rescue Lab::Lims::Config::ConfigNotFound => e
        Rails.logger.warn("Check for realtime updates failed: #{e.message}")
        false
      end

      def self.lims_api(target = Lab::Lims::Config::MASTER_TARGET)
        Lab::Lims::ApiFactory.create_api(target:)
      end

      def self.target_names
        Lab::Lims::ApiFactory.target_names
      end

      # Locals first, master last (see start_pull_worker)
      def self.pull_order_targets
        names = target_names
        (names - [Lab::Lims::Config::MASTER_TARGET]) + (names & [Lab::Lims::Config::MASTER_TARGET])
      end

      # Lock and log names keep their old names for master, so a site with only
      # master behaves exactly as before.
      def self.target_suffix(target)
        target.to_s == Lab::Lims::Config::MASTER_TARGET ? '' : "_#{target}"
      end

      ##
      # Runs the block for each NLIMS target. With one target it runs in this
      # process, as before; with more, each runs in its own forked process.
      def self.each_target_in_own_process(&block)
        names = target_names
        return names.each(&block) if names.size == 1

        pids = names.to_h { |target| [fork { block.call(target) }, target] }
        failed_targets = pids.filter_map do |pid, target|
          _pid, status = Process.wait2(pid)
          target unless status.success?
        end

        raise "LIMS worker failed for targets: #{failed_targets.join(', ')}" if failed_targets.any?
      end
    end
  end
end
