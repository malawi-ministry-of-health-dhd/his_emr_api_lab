# frozen_string_literal: true

module Lab
  module Lims
    # This class is responsible for handling the acknowledgement of lab orders
    class AcknowledgementWorker
      attr_reader :lims_api, :start_date, :accession_numbers, :patient_id, :target

      include Utils # for logger

      SECONDS_TO_WAIT_FOR_ORDERS = 30

      def initialize(lims_api, start_date: nil, accession_numbers: [], patient_id: nil, target: nil)
        @lims_api = lims_api
        @start_date = start_date
        @accession_numbers = accession_numbers
        @patient_id = patient_id
        @target = Utils.lims_target(lims_api, target)
      end

      def push_acknowledgement(batch_size: 1000, wait: false)
        last_id = 0 # primary key of the last acknowledgement handled
        loop do
          logger.info("Looking for new acknowledgements to push to LIMS (#{target})...")
          acknowledgements = Lab::AcknowledgementService.acknowledgements_pending_sync(batch_size,
                                                                                       start_date: start_date,
                                                                                       accession_numbers: accession_numbers,
                                                                                       patient_id: patient_id,
                                                                                       after: last_id,
                                                                                       target: target).all

          logger.debug("Found #{acknowledgements.size} acknowledgements...")
          acknowledgements.each do |acknowledgement|
            # Moves past a failing acknowledgement too, so the next batch doesn't
            # fetch it again; it is retried on the worker's next run.
            last_id = acknowledgement.id
            Lab::AcknowledgementService.push_acknowledgement(acknowledgement, @lims_api, target: target)
          rescue StandardError => e
            logger.error("Failed to push acknowledgement ##{acknowledgement.order_id}: #{e.class} - #{e.message}")
          end

          # If no records found or not waiting, check if we should continue
          if acknowledgements.empty?
            break unless wait
          elsif !wait && acknowledgements.size < batch_size
            # Processed final partial batch in one-shot mode
            logger.info("Processed final batch of #{acknowledgements.size} acknowledgements")
            break
          elsif !wait
            # More records likely exist, continue processing
            logger.info('Batch complete, checking for more acknowledgements...')
            next
          end

          logger.info('Waiting for acknowledgements...')
          sleep(Lab::Lims::Config.updates_poll_frequency)
        end
      end
    end
  end
end
