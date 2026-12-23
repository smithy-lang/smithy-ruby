# frozen_string_literal: true

require 'cgi'
require 'ipaddr'
require 'uri'

module Smithy
  module Client
    # Functions in the Smithy rules engine are named routines that
    # operate on a finite set of specified inputs, returning an output.
    # The rules engine has a set of included functions that can be
    # invoked without additional dependencies, called the standard library.
    module EndpointRules
      HOST_LABEL = /\A(?!-)[a-zA-Z0-9-]{1,63}(?<!-)\z/

      # The form of an IPv4 address: four groups of digits separated by dots
      IPV4_FORM = /\A\d{1,3}(?:\.\d{1,3}){3}\z/

      # Regex that extracts anything in square brackets
      BRACKET_REGEX = /\[(.*?)\]/

      # An Endpoint resolved by an EndpointProvider. Its properties and headers can be frozen and shared with other
      # endpoints, so do not change them.
      class Endpoint
        # Shared default for omitted +properties+ or +headers+. It is
        # frozen so endpoints can share it safely.
        EMPTY = {}.freeze

        # @param [String] url
        # @param [Hash] properties ({})
        # @param [Hash] headers ({})
        def initialize(url, properties = EMPTY, headers = EMPTY)
          @url = url
          @properties = properties
          @headers = headers
        end

        # The URL of the endpoint.
        # @return [String]
        attr_accessor :url

        # The authentication schemes supported by the endpoint.
        # @return [Hash]
        attr_accessor :properties

        # The headers to include in requests to the endpoint.
        # @return [Hash]
        attr_accessor :headers
      end

      # Evaluates whether the input string is a compliant RFC 1123 host segment.
      # When allowSubDomains is true, evaluates whether the input string is
      # composed of values that are each compliant RFC 1123 host segments
      # joined by dot (.) characters.
      # @api private
      def self.valid_host_label?(value, allow_sub_domains)
        return false if value.empty?

        if allow_sub_domains
          labels = value.split('.', -1)
          return labels.all? { |l| valid_host_label?(l, false) }
        end

        HOST_LABEL.match?(value)
      end

      # Computes a URL structure given an input string.
      # @api private
      def self.parse_url(value)
        URL.new(value).as_json
      rescue ArgumentError, URI::InvalidURIError
        nil
      end

      # Computes a portion of a given string based on
      # the provided start and end indices.
      # @api private
      def self.substring(input, start, stop, reverse)
        return nil if start >= stop || input.size < stop

        return nil unless input.ascii_only?

        return input[start...stop] unless reverse

        r_start = input.size - stop
        r_stop = input.size - start
        input[r_start...r_stop]
      end

      # Divides a string into substrings on a non-empty delimiter. A limit of
      # 0 splits on every occurrence, 1 does not split, and any larger limit
      # produces at most that many parts.
      # @api private
      def self.split(value, delimiter, limit)
        return [''] if value.empty?

        value.split(delimiter, limit.zero? ? -1 : limit)
      end

      # Performs RFC 3986#section-2.1 defined percent-encoding on the input value.
      # @api private
      def self.uri_encode(value)
        CGI.escapeURIComponent(value.encode('UTF-8'))
      end

      # isSet(value: Option<T>) bool
      # @api private
      def self.set?(value)
        !value.nil?
      end

      # not(value: bool) bool
      # @api private
      def self.not?(bool)
        !bool
      end

      # getAttr(value: Object | Array, path: string) Document
      # @api private
      def self.attr(value, path)
        parts = path.split('.')

        val = attr_brackets(parts, value)

        if parts.size == 1
          val
        else
          attr(val, parts.slice(1..-1).join('.')) # rubocop:disable Style/Attr
        end
      end

      # stringEquals(value1: string, value2: string) bool
      # @api private
      def self.string_equals?(value1, value2)
        value1 == value2
      end

      # booleanEquals(value1: bool, value2: bool) bool
      # @api private
      def self.boolean_equals?(value1, value2)
        value1 == value2
      end

      # @api private
      class URL
        def initialize(url)
          uri = URI(url)
          @scheme = uri.scheme
          # only support http and https schemes
          raise ArgumentError unless %w[https http].include?(@scheme)

          # do not support query
          raise ArgumentError if uri.query

          @authority = extract_authority(url, uri)
          @path = uri.path
          @normalized_path = uri.path + (uri.path[-1] == '/' ? '' : '/')
          @is_ip = ip?(uri.host)
        end

        attr_reader :scheme, :authority, :path, :normalized_path, :is_ip

        def as_json(*)
          {
            'scheme' => scheme,
            'authority' => authority,
            'path' => path,
            'normalizedPath' => normalized_path,
            'isIp' => is_ip
          }
        end

        private

        def extract_authority(url, uri)
          # don't include port if it's default and not parsed originally
          if uri.default_port == uri.port && !url.include?(":#{uri.port}")
            uri.host
          else
            "#{uri.host}:#{uri.port}"
          end
        end

        # IPAddr raises an error for every host name, which is slow. Only a host that looks like an IP address is
        # passed to it.
        def ip?(host)
          return false if host.is_a?(String) && !host.include?(':') && !host.match?(IPV4_FORM)

          IPAddr.new(host)
          true
        rescue IPAddr::InvalidAddressError
          false
        end
      end

      def self.attr_brackets(parts, value)
        if (index = parts.first[BRACKET_REGEX, 1])
          # remove brackets and index from part before indexing
          if (base = parts.first.gsub(BRACKET_REGEX, '')) && !base.empty?
            value[base][index.to_i]
          else
            value[index.to_i]
          end
        else
          value[parts.first]
        end
      end
    end
  end
end
