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

        def function(function)
          case function['fn']
          when 'coalesce' then coalesce(function['argv'])
          when 'ite' then ite(function['argv'])
          else
            args = function['argv'].map { |arg| fn_arg(arg) }.join(', ')
            "#{fn_name(function['fn'])}(#{args})"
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
