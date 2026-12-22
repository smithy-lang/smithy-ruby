# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'rspec/core/rake_task'
require 'tmpdir'

require_relative '../gems/smithy/spec/spec_helper'

# The smithy-rules-engine-tests version the endpoint fixtures are synced from. Matches the Smithy CLI used by CI.
RULES_ENGINE_TESTS_VERSION = '1.74.0'

namespace :smithy do
  task 'spec' => %w[spec:unit spec:endpoints spec:protocols]

  RSpec::Core::RakeTask.new('spec:unit') do |t|
    t.pattern = 'gems/smithy/spec/**/*_spec.rb'
    t.rspec_opts = '--format documentation'
    t.rspec_opts += ' --tag rbs_test' if ENV['SMITHY_RUBY_RBS_TEST']
  end

  task 'spec:endpoints' do
    generated_spec_task('fixtures/endpoints')
  end

  task 'spec:protocols' do
    generated_spec_task('protocol_tests')
  end

  desc 'Run RBS spy tests for unit tests and generated specs.'
  task 'rbs' => %w[rbs:unit rbs:endpoints rbs:protocols]

  desc 'Run RBS spy tests for all unit tests that use fixtures.'
  task 'rbs:unit' do
    env = { 'SMITHY_RUBY_RBS_TEST' => 'true' }
    sh(env, 'bundle exec rake smithy:spec:unit')
  end

  desc 'Run RBS spy tests for all generated endpoint provider specs.'
  task 'rbs:endpoints' do
    generated_spec_task('fixtures/endpoints', rbs_test: true)
  end

  desc 'Run RBS spy tests for all generated protocol test specs.'
  task 'rbs:protocols' do
    generated_spec_task('protocol_tests', rbs_test: true)
  end

  def generated_spec_task(suite, rbs_test: false) # rubocop:disable Metrics
    plans = []
    spec_paths = []
    sig_paths = %w[gems/smithy-client/sig gems/smithy-schema/sig]
    rbs_targets = %w[Smithy Smithy::* Smithy::Client Smithy::Schema Smithy::Client::* Smithy::Schema::*]
    Dir.glob("gems/smithy/spec/#{suite}/*/model.json") do |model_path|
      test_name = model_path.split('/')[-2]
      test_module = test_name.gsub('-', '').camelize
      plan = SpecHelper.generate_gem(test_module, :client, model: JSON.load_file(model_path))
      plans << plan
      spec_paths << "#{plan.destination_root}/spec"
      sig_paths << "#{plan.destination_root}/sig"
      rbs_targets += [test_module, "#{test_module}::*"]
    end
    env =
      if rbs_test
        {
          'RUBYOPT' => '-r bundler/setup -r rbs/test/setup',
          'RBS_TEST_RAISE' => 'true',
          'RBS_TEST_LOGLEVEL' => 'error',
          'RBS_TEST_OPT' => sig_paths.map { |p| "-I #{p}" }.join(' '),
          'RBS_TEST_TARGET' => "\"#{rbs_targets.join(',')}\"",
          'RBS_TEST_DOUBLE_SUITE' => 'rspec'
        }
      else
        {}
      end
    sh(env, "bundle exec rspec #{spec_paths.join(' ')} --format documentation")
  ensure
    plans.each { |plan| SpecHelper.cleanup_gem(plan) }
  end

  desc 'Convert all fixture smithy models to JSON AST.'
  task 'sync-fixtures' do
    smithy_build_files = Dir.glob('gems/smithy/spec/fixtures/**/smithy-build.json')
    Dir.glob('gems/smithy/spec/fixtures/**/model.smithy') do |model_path|
      config_arguments =
        smithy_build_files
        .select { |file| model_path.include?(File.dirname(file)) }
        .each { |file| FileUtils.touch(file) } # https://github.com/smithy-lang/smithy/issues/2537
        .map { |file| " --config #{file}" }
        .join
      # AST command does not allow transforms when including config files. Instead, use --aut
      # to simplify the model. However, this can create cases where the model and then the
      # implementation is not accurate, so we first validate the model using dependencies
      # from the config file before syncing.
      sh("smithy validate --severity DANGER#{config_arguments} #{model_path}")
      out_path = model_path.sub('.smithy', '.json')
      sh("smithy ast --aut #{model_path} > #{out_path}")
    end
  end

  desc 'Sync the endpoint fixtures from the upstream smithy-rules-engine-tests package'
  task 'sync-endpoint-tests' do
    fixtures_dir = 'gems/smithy/spec/fixtures/endpoints'
    Dir.mktmpdir do |dir|
      dependency = "software.amazon.smithy:smithy-rules-engine-tests:#{RULES_ENGINE_TESTS_VERSION}"
      File.write("#{dir}/smithy-build.json", JSON.generate(version: '1.0', maven: { dependencies: [dependency] }))
      sh("smithy ast --config #{dir}/smithy-build.json > #{dir}/model.json")
      shapes = JSON.load_file("#{dir}/model.json")['shapes']
      services = shapes.select { |id, shape| shape['type'] == 'service' && id.start_with?('smithy.rules.tests#') }

      FileUtils.rm_rf(Dir.glob("#{fixtures_dir}/*/"))
      services.each_key do |service_id|
        fixture = service_id.split('#').last.delete_suffix('Service').delete_suffix('Test').underscore.dasherize
        puts "Syncing endpoint tests for #{fixture}..."
        FileUtils.mkdir_p("#{fixtures_dir}/#{fixture}")
        model = { 'smithy' => '2.0', 'shapes' => reachable_shapes(shapes, service_id) }
        File.write("#{fixtures_dir}/#{fixture}/model.json", "#{JSON.pretty_generate(model, indent: '    ')}\n")
      end
    end
  end

  # The shapes that a shape refers to, directly or through other shapes. Trait names are not followed.
  def reachable_shapes(shapes, shape_id, found = {})
    return found if found.key?(shape_id) || !shapes.key?(shape_id)

    found[shape_id] = shapes[shape_id]
    shape_references(shapes[shape_id]).each { |id| reachable_shapes(shapes, id, found) }
    found
  end

  def shape_references(node)
    case node
    when String then [node]
    when Array then node.flat_map { |n| shape_references(n) }
    when Hash then node.values.flat_map { |n| shape_references(n) }
    else []
    end
  end

  desc 'Build the upstream protocol tests and copy the source JSON to the test folder'
  task 'sync-protocol-tests' do
    protocol_tests_dir = 'gems/smithy/spec/protocol_tests'
    smithy_build_file = "#{protocol_tests_dir}/smithy-build.json"
    skip_tests_file = File.join(Gem::Specification.find_by_name('smithy').full_gem_path, 'model/skip_tests.smithy')
    FileUtils.touch(smithy_build_file) # https://github.com/smithy-lang/smithy/issues/2537
    sh("smithy build --config #{protocol_tests_dir}/smithy-build.json #{skip_tests_file}")

    # Ideally should have a manifest, but use the smithy-build as the source of truth.
    build_file = JSON.load_file(smithy_build_file)
    build_file['projections'].each_key do |projection_name|
      FileUtils.mkdir_p("#{protocol_tests_dir}/#{projection_name}")
      puts "Syncing protocol tests for #{projection_name}..."
      FileUtils.cp(
        "build/smithy/#{projection_name}/model/model.json",
        "#{protocol_tests_dir}/#{projection_name}/model.json"
      )
    end
  end
end
