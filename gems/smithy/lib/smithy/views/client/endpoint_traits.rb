# frozen_string_literal: true

module Smithy
  module Views
    module Client
      # Finds the endpoint rules trait of a service.
      # @api private
      module EndpointTraits
        BDD = 'smithy.rules#endpointBdd'
        RULE_SET = 'smithy.rules#endpointRuleSet'

        # @param [Hash] service the service shape
        def self.bdd?(service)
          service.fetch('traits', {}).key?(BDD)
        end

        # The endpointBdd trait takes priority over the endpointRuleSet trait
        # @param [Hash] service the service shape
        def self.rules(service)
          traits = service.fetch('traits', {})
          traits[BDD] || traits[RULE_SET]
        end
      end
    end
  end
end
