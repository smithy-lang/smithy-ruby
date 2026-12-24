# frozen_string_literal: true

require 'active_support/core_ext/object/blank'

module Smithy
  module Views
    module Client
      # Generates an endpoint provider from the +smithy.rules#endpointBdd+ trait.
      #
      # The BDD nodes are decoded at generation time and emitted as three frozen,
      # parallel integer arrays. Each condition and each result is emitted exactly
      # once, as an arm of a +case+ statement inside the traversal loop of +resolve+.
      # Variables assigned by conditions are plain locals, since a BDD never
      # backtracks.
      # @api private
      class EndpointBddProvider < View
        RESULT_BASE = 100_000_000

        # Locals used by the generated traversal loop. An assigned variable must not
        # reuse one of them.
        RESERVED_LOCALS = %w[parameters ref idx cond].freeze

        include EndpointRuleExpressions

        def initialize(plan)
          @plan = plan
          @model = plan.model
          @bdd = EndpointTraits.rules(@plan.service.values.first)
          @conditions = @bdd['conditions']
          @results = @bdd['results']
          @endpoint_function_bindings = plan.welds.map(&:endpoint_function_bindings).reduce({}, :merge)
          @locals = assigned_variables.to_h { |name| [name, name.underscore] }
          @temp_count = 0
          @static_constants = {}
          super()
        end

        def parameters
          @parameters ||= @bdd['parameters'].map { |id, data| EndpointParameter.new(id, data, @plan) }
        end

        def assigned_locals
          @locals.values
        end

        def module_name
          @plan.module_name
        end

        def root_ref
          @bdd['root']
        end

        def conds
          polarity_arrays[0]
        end

        def highs
          polarity_arrays[1]
        end

        def lows
          polarity_arrays[2]
        end

        # The value added to a reference to get its index in the node arrays
        def offset
          node_arrays[0].size
        end

        def result_base
          RESULT_BASE
        end

        # Each element is the code of one +when+ arm of the condition +case+
        def condition_arms
          @condition_arms ||= @conditions.each_with_index.map do |condition, index|
            "when #{index} then #{condition_code(condition)}"
          end
        end

        # Each element is the code of one +when+ arm of the result +case+. Index 0 is
        # the implicit NoMatchRule, which is not part of the trait's results.
        def result_arms
          @result_arms ||= begin
            arms = ['when 0 then raise ArgumentError, "No endpoint rule matched"']
            @results.each_with_index { |result, index| arms << "when #{index + 1} then #{result_code(result)}" }
            arms
          end
        end

        # The shared properties and headers, as constant name mapped to Ruby code
        def static_constants
          result_arms # generating the results collects the constants
          @static_constants.invert
        end

        def ref_literal(value)
          return value.to_s if value.abs < RESULT_BASE

          value.to_s.gsub(/(\d)(?=(\d{3})+$)/, '\1_')
        end

        private

        # Decodes the nodes, which are three signed 32-bit big-endian integers per
        # node: [conditionIndex, highRef, lowRef].
        def node_arrays
          @node_arrays ||= begin
            count = @bdd['nodeCount']
            ints = @bdd['nodes'].unpack1('m0').unpack('l>*')
            raise ArgumentError, "endpointBdd nodeCount #{count} does not match the nodes" unless ints.size == count * 3

            triples = ints.each_slice(3).to_a
            raise ArgumentError, 'endpointBdd is missing its terminal node' unless triples.first == [-1, 1, -1]

            triples.transpose
          end
        end

        # The nodes at the index of each reference that is used, so that a reference indexes its node directly. A
        # node that is referenced as a complement edge is stored again with its high and low references swapped,
        # which is what traversing a complement edge means. Slots that no reference reaches are 0.
        def polarity_arrays
          @polarity_arrays ||= begin
            triples = Array.new((2 * offset) + 1) { [0, 0, 0] }
            used_references.each { |ref| triples[offset + ref] = polarity_node(ref) }
            triples.transpose
          end
        end

        def used_references
          _, highs, lows = node_arrays
          used = (highs + lows + [root_ref]).to_set
          (2..offset).flat_map { |node| [node, -node] }.select { |ref| used.include?(ref) }
        end

        def polarity_node(ref)
          conds, highs, lows = node_arrays
          node = ref.abs - 1
          high, low = [highs[node], lows[node]].map { |r| r.abs == 1 ? RESULT_BASE : r }
          ref.negative? ? [conds[node], low, high] : [conds[node], high, low]
        end

        # Parameters are read through +parameters+, so only other assigned variables
        # and the locals of the traversal loop can conflict with an assigned variable.
        def assigned_variables
          names = @conditions.filter_map { |c| c['assign'] }.uniq
          locals = names.map(&:underscore)
          if locals.uniq.size != locals.size
            raise ArgumentError, "Assigned variables are ambiguous when underscored: #{names}"
          end
          if locals.intersect?(RESERVED_LOCALS)
            raise ArgumentError, "Assigned variables conflict with generated locals: #{locals & RESERVED_LOCALS}"
          end

          names
        end

        # A condition matches unless its result is nil or false
        def condition_code(condition)
          if condition['assign']
            "!!(#{condition['assign'].underscore} = #{function(condition)})"
          else
            function(condition)
          end
        end

        def result_code(result)
          case result['type']
          when 'error'
            "raise ArgumentError, #{str(result['error'])}"
          when 'endpoint'
            endpoint(result['endpoint'])
          else
            raise "Unknown result type: #{result['type']}"
          end
        end

        def endpoint(endpoint)
          properties = endpoint['properties'].presence
          headers = endpoint['headers'].presence
          args = [str(endpoint['url'])]
          if properties || headers
            args << (properties ? hash_argument(properties) : 'Smithy::Client::EndpointRules::Endpoint::EMPTY')
          end
          args << hash_argument(headers) if headers
          "Smithy::Client::EndpointRules::Endpoint.new(#{args.join(', ')})"
        end

        # Properties and headers without templates never change, so they become shared frozen constants.
        # The others are built on every resolve.
        def hash_argument(hash)
          return templated_hash_to_s(hash) unless static?(hash)

          literal = frozen_literal(hash)
          @static_constants[literal] ||= "STATIC_#{@static_constants.size}"
        end

        def static?(value)
          case value
          when Hash then value.values.all? { |v| static?(v) }
          when Array then value.all? { |v| static?(v) }
          when String then !value.match?(/\{.+?\}/)
          else true
          end
        end

        def frozen_literal(value)
          case value
          when Hash then "{#{value.map { |k, v| "#{k.inspect} => #{frozen_literal(v)}" }.join(', ')}}.freeze"
          when Array then "[#{value.map { |v| frozen_literal(v) }.join(', ')}].freeze"
          else value.inspect
          end
        end
      end
    end
  end
end
