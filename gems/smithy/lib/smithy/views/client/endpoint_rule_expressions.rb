# frozen_string_literal: true

module Smithy
  module Views
    module Client
      # Generates Ruby expressions from endpoint rule functions, references and
      # templates. The including class provides +@endpoint_function_bindings+, a hash
      # from function name to Ruby method, +@locals+, a hash from the name of each
      # assigned variable to its local variable name, and +@temp_count+.
      # @api private
      module EndpointRuleExpressions
        private

        def str(str)
          if str.is_a?(Hash)
            if str['ref']
              variable(str['ref'])
            elsif str['fn']
              function(str)
            else
              raise "Unknown string type: #{str}"
            end
          else
            template_str(str)
          end
        end

        def template_str(string, wrap: true)
          string.scan(/\{.+?\}/).each do |capture|
            value = capture[1..-2] # strips curly brackets
            string = string.gsub(capture, "\#{#{template_replace(value)}}")
          end
          string = string.gsub('"', '\"')
          wrap ? "\"#{string}\"" : string
        end

        def template_replace(value)
          indexes = value.split('#')
          res = variable(indexes.shift)
          res + indexes.map do |index|
            "['#{index}']"
          end.join
        end

        def templated_hash_to_s(hash)
          template_hash_values(hash).to_s.gsub('\#{', '#{') # unescape references
        end

        def template_hash_values(hash)
          hash.transform_values { |v| template_hash_value(v) }
        end

        def template_hash_value(value)
          case value
          when Hash
            template_hash_values(value)
          when Array
            value.map { |v| template_hash_value(v) }
          when String
            template_str(value, wrap: false)
          else
            value
          end
        end

        # The functions that are trivial and always the same (coalesce, ite, isSet, not, booleanEquals,
        # stringEquals, and getAttr with a literal path) become plain Ruby, not calls to the rule functions.
        def function(function)
          argv = function['argv']
          case function['fn']
          when 'coalesce' then coalesce(argv)
          when 'ite' then ite(argv)
          when 'getAttr' then get_attr(function)
          else operator(function) || function_call(function)
          end
        end

        def operator(function)
          argv = function['argv']
          case function['fn']
          when 'isSet' then "!#{fn_arg(argv[0])}.nil?"
          when 'not' then "!(#{fn_arg(argv[0])})"
          when 'stringEquals' then substring_equals(argv) || equals(argv)
          when 'booleanEquals' then equals(argv)
          end
        end

        def equals(argv)
          "(#{fn_arg(argv[0])} == #{fn_arg(argv[1])})"
        end

        def function_call(function)
          args = function['argv'].map { |arg| fn_arg(arg) }.join(', ')
          "#{fn_name(function['fn'])}(#{args})"
        end

        def substring_equals(argv)
          slice = substring_slice(argv)
          return unless slice

          input, start, stop, literal, reverse = slice
          value = fn_arg(input)
          "(#{value}.ascii_only? && #{slice_equals_literal(value, start, stop, literal, reverse)})"
        end

        def substring_slice(argv)
          function, literal = argv
          function, literal = literal, function unless function.is_a?(Hash)
          substring = coalesced_substring(function)
          return unless substring && literal.is_a?(String)

          input, start, stop, reverse = substring['argv']
          [input, start, stop, literal, reverse] if slice?(input, start, stop, reverse, literal)
        end

        def coalesced_substring(function)
          return unless function.is_a?(Hash) && function['fn'] == 'coalesce' && function['argv'].size == 2
          return unless function['argv'][1] == ''

          substring = function['argv'][0]
          substring if substring.is_a?(Hash) && substring['fn'] == 'substring'
        end

        def slice?(input, start, stop, reverse, literal)
          input.is_a?(Hash) && input['ref'] && start.is_a?(Integer) && stop.is_a?(Integer) &&
            [true, false].include?(reverse) && start >= 0 && slice_literal?(literal, stop - start)
        end

        def slice_literal?(literal, size)
          !literal.empty? && literal.size == size && literal.ascii_only? && !literal.include?('{')
        end

        # Returns Ruby code that checks whether the part of the input from start to stop is the literal.
        # If the input is too short, the check is false, as it is in the rule.
        def slice_equals_literal(value, start, stop, literal, reverse)
          quoted = literal.inspect
          if reverse
            start.zero? ? "#{value}.end_with?(#{quoted})" : "#{value}[-#{stop}, #{literal.size}] == #{quoted}"
          elsif start.zero?
            "#{value}.start_with?(#{quoted})"
          else
            "#{value}[#{start}, #{literal.size}] == #{quoted}"
          end
        end

        def get_attr(function)
          object, path = function['argv']
          steps = attr_steps(path)
          return function_call(function) unless steps

          steps.reduce(fn_arg(object)) { |expression, step| "#{expression}[#{step}]" }
        end

        def attr_steps(path)
          return unless path.is_a?(String)

          path.split('.').flat_map do |part|
            case part
            when /\A\w+\z/ then [part.inspect]
            when /\A(\w+)\[(-?\d+)\]\z/ then [Regexp.last_match(1).inspect, Regexp.last_match(2)]
            when /\A\[(-?\d+)\]\z/ then [Regexp.last_match(1)]
            else return nil
            end
          end
        end

        # coalesce returns the first argument that is not nil, or the last argument
        def coalesce(argv)
          head, *tail = argv
          return fn_arg(head) if tail.empty?
          return fn_arg(head) unless head.is_a?(Hash) # a literal is never nil

          rest = coalesce(tail)
          if head['ref']
            value = fn_arg(head)
            "(#{value}.nil? ? #{rest} : #{value})"
          else
            temp = temp_variable
            "((#{temp} = #{fn_arg(head)}).nil? ? #{rest} : #{temp})"
          end
        end

        # if-then-else
        def ite(argv)
          condition, true_value, false_value = argv.map { |arg| fn_arg(arg) }
          "(#{condition} ? #{true_value} : #{false_value})"
        end

        def temp_variable
          loop do
            name = "_t#{@temp_count}"
            @temp_count += 1
            return name unless @locals.value?(name)
          end
        end

        def fn_arg(arg)
          if arg.is_a?(Hash)
            if arg['ref']
              variable(arg['ref'])
            elsif arg['fn']
              function(arg)
            else
              raise "Unexpected argument type: #{arg}"
            end
          elsif arg.is_a?(String)
            template_str(arg)
          else
            arg
          end
        end

        def variable(variable)
          if (local = @locals[variable])
            local
          else
            "parameters.#{variable.underscore}"
          end
        end

        def fn_name(function)
          unless (binding = @endpoint_function_bindings[function])
            raise ArgumentError, "No endpoint function binding registered for #{function}"
          end

          binding
        end
      end
    end
  end
end
