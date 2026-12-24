# frozen_string_literal: true

require_relative '../../spec_helper'

describe 'Client: EndpointProvider', rbs_test: true do
  ['generated client gem', 'generated client from source code'].each do |context|
    next if ENV['SMITHY_RUBY_RBS_TEST'] && context != 'generated client gem'

    context context do
      include_context context, 'EndpointDefaults', fixture: 'endpoints/default-values'

      subject { EndpointDefaults::EndpointProvider.new }

      describe '#resolve' do
        it 'resolves the endpoint' do
          params = EndpointDefaults::EndpointParameters.new(bar: 'bar', baz: 'baz')

          endpoint = subject.resolve(params)
          expect(endpoint).to be_a(Smithy::Client::EndpointRules::Endpoint)
          expect(endpoint.url).to eq('https://example.com/baz')
        end

        it 'raises errors from rules' do
          params = EndpointDefaults::EndpointParameters.new(bar: nil, baz: 'baz')
          expect do
            subject.resolve(params)
          end.to raise_error(ArgumentError, 'endpoint error')
        end
      end
    end
  end

  context 'endpointBdd trait' do
    include_context 'generated client gem', 'EndpointBdd', fixture: 'endpoints/coalesce'

    subject { EndpointBdd::EndpointProvider.new }

    it 'resolves the endpoint from the BDD' do
      params = EndpointBdd::EndpointParameters.new(test_case_id: '1', opt1: 'opt1Value', opt2: 'opt2Value')

      expect { subject.resolve(params) }.to raise_error(ArgumentError, 'The value is: opt1Value')
    end

    it 'indexes the nodes by reference and ends the traversal at a result' do
      source = File.read("#{@plan.destination_root}/lib/#{@plan.gem_name}/endpoint_provider.rb")

      expect(source).to include('OFFSET = ', 'idx = ref + OFFSET', 'while ref < 100_000_000')
      expect(source).not_to include('is_complement')
    end

    it 'generates conditions and results once and lowers coalesce' do
      source = File.read("#{@plan.destination_root}/lib/#{@plan.gem_name}/endpoint_provider.rb")

      expect(source).to include('CONDS = [', 'HIGHS = [', 'LOWS = [')
      expect(source).not_to include('EndpointRules.coalesce')
      expect(source).to include('.nil? ?')
    end
  end
  context 'endpointBdd trait when no rule matches' do
    include_context 'generated client gem', 'EndpointBddNoMatch', fixture: 'endpoints/get-attr'

    it 'raises an error' do
      params = EndpointBddNoMatch::EndpointParameters.new

      expect do
        EndpointBddNoMatch::EndpointProvider.new.resolve(params)
      end.to raise_error(ArgumentError, 'No endpoint rule matched')
    end
  end
end
