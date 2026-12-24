# frozen_string_literal: true

# This is generated code!

module ShapeService
  # Endpoint parameters used to resolve endpoints per request.
  # @!attribute endpoint
  #   Endpoint used for making requests. Should be formatted as a URI.
  #   @return [String]
  EndpointParameters = Struct.new(
    nil,
    :endpoint,
    keyword_init: true
  ) do
    def initialize(options = {})
      self.endpoint = options.fetch(:endpoint, nil)
    end

    # @api private
    def self.create(context)
      config = context.config

      instance = allocate
      instance.endpoint = config.endpoint
      instance
    end
  end
end
