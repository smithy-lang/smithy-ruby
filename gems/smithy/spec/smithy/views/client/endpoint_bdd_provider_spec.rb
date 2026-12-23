# frozen_string_literal: true

require_relative '../../../spec_helper'

module Smithy
  module Views
    module Client
      describe EndpointBddProvider do
        subject do
          described_class.allocate.tap do |view|
            view.instance_variable_set(:@static_constants, {})
            view.instance_variable_set(:@locals, {})
          end
        end

        let(:constants) { subject.instance_variable_get(:@static_constants).invert }

        let(:static) { { 'authSchemes' => [{ 'name' => 'sigv4', 'signingName' => 's3' }] } }
        let(:static_literal) { '{"authSchemes" => [{"name" => "sigv4", "signingName" => "s3"}.freeze].freeze}.freeze' }

        it 'shares one frozen constant for properties without templates' do
          expect(subject.send(:hash_argument, static)).to eq('STATIC_0')
          expect(subject.send(:hash_argument, static.dup)).to eq('STATIC_0')
          expect(subject.send(:hash_argument, { 'x' => 'y' })).to eq('STATIC_1')
          expect(constants).to eq('STATIC_0' => static_literal, 'STATIC_1' => '{"x" => "y"}.freeze')
        end

        it 'builds properties with templates for every resolve' do
          templated = { 'signingRegion' => '{Region}' }

          expect(subject.send(:hash_argument, templated)).not_to start_with('STATIC_')
          expect(constants).to be_empty
        end
      end
    end
  end
end
