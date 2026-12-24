# frozen_string_literal: true

require_relative '../../spec_helper'

module Smithy
  module Client
    module Http
      describe Request do
        subject { Request.new }

        describe '#endpoint' do
          it 'defaults to nil' do
            expect(subject.endpoint).to eq(nil)
          end

          it 'can be set in the constructor' do
            endpoint = 'https://example.com/'
            req = Request.new(endpoint: endpoint)
            expect(req.endpoint).to eq(URI.parse(endpoint))
          end

          it 'can be blanked out' do
            req = Request.new(endpoint: 'https://example.com')
            req.endpoint = nil
            expect(req.endpoint).to be(nil)
          end

          it 'converts strings to URIs' do
            subject.endpoint = 'http://example.com'
            expect(subject.endpoint).to be_kind_of(URI::HTTP)
            expect(subject.endpoint).to eq(URI.parse('http://example.com'))
          end

          it 'gives each request its own URI for the same string' do
            other = Request.new
            subject.endpoint = 'https://example.com/a'
            other.endpoint = 'https://example.com/a'
            expect(subject.endpoint).to eq(other.endpoint)
            expect(subject.endpoint).not_to be(other.endpoint)

            other.endpoint.host = 'changed.example.com'
            other.endpoint.path += '/b'
            expect(subject.endpoint.to_s).to eq('https://example.com/a')
            third = Request.new(endpoint: 'https://example.com/a')
            expect(third.endpoint.to_s).to eq('https://example.com/a')
          end

          it 'lets the strings of the URI be changed in place for every request' do
            3.times do
              request = Request.new(endpoint: 'https://example.com/a?b=c')
              request.endpoint.host << '.test'
              request.endpoint.path << '/d'
              request.endpoint.query << '&e=f'
              expect(request.endpoint.to_s).to eq('https://example.com.test/a/d?b=c&e=f')
            end
            expect(Request.new(endpoint: 'https://example.com/a?b=c').endpoint.to_s).to eq('https://example.com/a?b=c')
          end

          it 'parses a URL the same way as URI.parse' do
            urls = %w[
              https://example.com http://example.com https://a.b.example.com/ https://example.com:8443/a/b-c_d.e
              http://localhost:8000 https://example.com?a=b https://user@example.com https://[::1]:8080/a
              https://example.com/a%20b HTTPS://EXAMPLE.com https://example.com:/
            ]
            urls.each do |url|
              2.times do
                parsed = Request.new(endpoint: url).endpoint
                expect(parsed).to eq(URI.parse(url))
                expect(parsed.instance_variables.to_h { |n| [n, parsed.instance_variable_get(n)] })
                  .to eq(URI.parse(url).instance_variables.to_h { |n| [n, URI.parse(url).instance_variable_get(n)] })
              end
            end
          end

          it 'raises for a URL that URI.parse does not accept' do
            ['https://example.com/a b', "https://example.com/\u00e9", 'https://a\b'].each do |url|
              expect { Request.new(endpoint: url) }.to raise_error(URI::InvalidURIError)
            end
          end

          it 'keeps a bounded number of parsed endpoints' do
            (Request::PARSED_ENDPOINTS_LIMIT * 2).times do |i|
              expect(Request.new(endpoint: "https://example#{i}.com").endpoint.host).to eq("example#{i}.com")
            end
            expect(Request.instance_variable_get(:@parsed_endpoints).size).to eq(Request::PARSED_ENDPOINTS_LIMIT)
          end

          it 'supports https endpoints' do
            subject.endpoint = 'https://example.com'
            expect(subject.endpoint).to be_kind_of(URI::HTTPS)
            expect(subject.endpoint).to eq(URI.parse('https://example.com'))
          end

          it 'raises when endpoint is not a uri' do
            expect { subject.endpoint = 'generic' }
              .to raise_error(ArgumentError)
          end
        end

        describe '#http_method' do
          it 'defaults to GET' do
            expect(subject.http_method).to eq('GET')
          end

          it 'can be set in the constructor' do
            req = Request.new(http_method: 'POST')
            expect(req.http_method).to eq('POST')
          end
        end

        describe '#headers' do
          it 'defaults to a Http::Headers' do
            expect(subject.headers).to be_kind_of(Headers)
          end

          it 'casts incoming headers as a Http::Headers object' do
            req = Request.new(headers: { 'User-Agent' => 'ua' })
            expect(req.headers).to be_kind_of(Headers)
          end
        end

        describe '#body' do
          it 'defaults to an empty IO-like object' do
            expect(subject.body.read).to eq('')
          end

          it 'can be set in the constructor' do
            body = StringIO.new('body')
            expect(Request.new(body: body).body).to be(body)
          end

          it 'can be set as a string in the constructor' do
            req = Request.new(body: 'body')
            expect(req.body).to be_a(StringIO)
            expect(req.body.read).to eq('body')
          end

          it 'converts nil bodies into empty io objects' do
            subject.body = nil
            expect(subject.body.read).to eq('')
          end

          it 'can be set as a string in accessor' do
            subject.body = 'body'
            expect(subject.body).to be_a(StringIO)
            expect(subject.body.read).to eq('body')
          end
        end
      end
    end
  end
end
