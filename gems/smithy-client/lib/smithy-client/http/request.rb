# frozen_string_literal: true

require 'stringio'

module Smithy
  module Client
    module Http
      # Represents an HTTP request.
      class Request
        # @option options [String, URI::HTTP, URI::HTTPS, nil] :endpoint (nil)
        # @option options [String] :http_method ('GET')
        # @option options [Headers] :headers (Headers.new)
        # @option options [IO, StringIO, #read, #size, #rewind] :body (StringIO.new)
        def initialize(options = {})
          self.endpoint = options[:endpoint]
          @http_method = options[:http_method] || 'GET'
          @headers = Headers.new(options[:headers] || {})
          self.body = options[:body]
        end

        # @return [URI::HTTP, URI::HTTPS, nil]
        attr_reader :endpoint

        # @return [String]
        attr_accessor :http_method

        # @return [Headers]
        attr_reader :headers

        # @return [IO, StringIO]
        attr_reader :body

        # The number of parsed URLs to keep
        PARSED_ENDPOINTS_LIMIT = 32

        # Once the cache is full, it replaces the oldest URL after this many misses
        PARSED_ENDPOINTS_REPLACE_AFTER_MISSES = 64

        # A URL of the usual form, such as https://example.com:8443/path
        SIMPLE_URL = %r{\A(https?)://([a-zA-Z0-9.-]+)(?::(\d{1,5}))?(/[a-zA-Z0-9._~!$&'()*+,;=:/-]*)?\z}

        @parsed_endpoints = {}.freeze
        @parsed_endpoint_misses = 0

        class << self
          # Parses a URL, or copies a URI that was kept from an earlier parse, which is faster.
          # @api private
          def parse_endpoint(url)
            parsed = @parsed_endpoints[url]
            return copy_endpoint(parsed) if parsed

            keep_endpoint(url) if keep_endpoint?
            parse_uri(url)
          end

          private

          # URI.parse takes much longer than building the URI from the parts of a usual URL. Any other URL is
          # parsed by URI.parse.
          def parse_uri(url)
            match = SIMPLE_URL.match(url)
            return URI.parse(url) unless match

            scheme, host, port, path = match.captures
            uri_class = scheme == 'https' ? URI::HTTPS : URI::HTTP
            uri_class.new(scheme, nil, host, port&.to_i || uri_class::DEFAULT_PORT, nil, path || '',
                          nil, nil, nil, URI::RFC3986_PARSER, false)
          end

          def copy_endpoint(parsed)
            copy = parsed.dup
            copy.instance_variable_set(:@host, parsed.host.dup) if parsed.host
            copy.instance_variable_set(:@path, parsed.path.dup) if parsed.path
            copy.instance_variable_set(:@query, parsed.query.dup) if parsed.query
            copy
          end

          def keep_endpoint?
            return true if @parsed_endpoints.size < PARSED_ENDPOINTS_LIMIT

            ((@parsed_endpoint_misses += 1) % PARSED_ENDPOINTS_REPLACE_AFTER_MISSES).zero?
          end

          def keep_endpoint(url)
            parsed = parse_uri(url)
            parsed.instance_variables.each do |name|
              value = parsed.instance_variable_get(name)
              value.freeze if value.is_a?(String)
            end
            kept = @parsed_endpoints.size < PARSED_ENDPOINTS_LIMIT ? @parsed_endpoints : @parsed_endpoints.drop(1).to_h
            @parsed_endpoints = kept.merge(url => parsed.freeze).freeze
          end
        end

        # @param [String, URI::HTTP, URI::HTTPS, nil] endpoint
        def endpoint=(endpoint)
          endpoint = Request.parse_endpoint(endpoint) if endpoint.is_a?(String)
          unless endpoint.nil? || endpoint.is_a?(URI::HTTP) || endpoint.is_a?(URI::HTTPS)
            msg = 'invalid endpoint, expected URI::HTTP, URI::HTTPS, or nil, ' \
                  "got #{endpoint.inspect}"
            raise ArgumentError, msg
          end

          @endpoint = endpoint
        end

        # @param [#read, #size, #rewind] io
        def body=(io)
          @body =
            case io
            when nil then StringIO.new
            when String then StringIO.new(io)
            else io
            end
        end
      end
    end
  end
end
