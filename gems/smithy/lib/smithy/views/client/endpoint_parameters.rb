# frozen_string_literal: true

module Smithy
  module Views
    module Client
      # @api private
      class EndpointParameters < View
        def initialize(plan)
          @plan = plan
          @model = plan.model
          service = @plan.service
          @endpoint_rules = EndpointTraits.rules(service.values.first)
          @operations = Model::ServiceIndex.new(@model).operations_for(@plan.service)
          @parameters = @endpoint_rules['parameters'].map { |id, data| EndpointParameter.new(id, data, @plan) }
          @operation_params = build_operation_params

          super()
        end

        attr_reader :parameters, :operation_params

        def module_name
          @plan.module_name
        end

        # The statements of +create+ that set each parameter. A value from the operation takes priority over a value
        # from the config. If the value is nil, the parameter gets its default.
        def create_statements
          parameters.flat_map { |param| member_statements(param) }
        end

        private

        def member_statements(param)
          source = value_source(param)
          default = param.default_value
          return [] if source.nil? && default == 'nil'
          return ["instance.#{param.name} = #{default}"] if source.nil?
          return ["instance.#{param.name} = #{source}"] if default == 'nil'

          ["value = #{source}", "instance.#{param.name} = value.nil? ? #{default} : value"]
        end

        def value_source(param)
          name = param.name
          from_operation = operation_param_names.include?(name)
          if param.create_from_config?
            return param.value unless from_operation

            "operation_params.key?(:#{name}) ? operation_params[:#{name}] : #{param.value}"
          elsif from_operation
            "operation_params[:#{name}]"
          end
        end

        def operation_param_names
          @operation_param_names ||= @operation_params.values.flatten.map(&:name).uniq
        end

        def build_operation_params
          operation_params = {}
          @operations.each do |operation_id, operation|
            name = operation_id.split('#').last.underscore
            params = @endpoint_rules['parameters']
                     .map { |id, data| EndpointParameter.new(id, data, @plan, operation) }
                     .select { |p| p.source == 'operation' }
            operation_params[name] = params unless params.empty?
          end
          operation_params
        end
      end
    end
  end
end
