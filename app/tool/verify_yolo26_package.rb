#!/usr/bin/env ruby
# Verify checked-in assets and, optionally, the entire actual Runner.app or
# Flutter asset build. Does not launch the app, access a phone, or write files.
require 'yaml'
require 'digest'
require 'find'
require 'pathname'

EXPECTED = {
  'yolo26s-pathguide.tflite' => '54b0d0e2bcf2acff2bff1909ff47f3abd88042cfe796f677d87a7ee790fece04',
  'yolo26s-pathguide.json' => 'ca9744cb33853081c7b79b05a7ed3063e9bfecd57ee5fa739877b7fc7915637f',
  'yolo26n-coco.tflite' => 'de28c62bcf07c70553e4252f236343d83ed8298bb63d5289e428247a6b74e7d1',
  'yolo26n-coco.json' => '5eb8ed571296210389c2997daadd19b2815266a0d8d5df64d95f8e21788448e4'
}.freeze
# Identify retired weights even if renamed to a non-model extension.
RETIRED = {
  10_695_172 => 'a6366b71e3bd8c2cc1adff8e8777dac03b08f1dbbefd67422bddcfed42a2a4a0',
  10_694_183 => '8bbfa43b1fe2b440e608652e75fa86d15e571031c45b7b21f30689852468e3c9'
}.freeze

def assert_inventory(root, models)
  actual = models.children.map { |f| f.basename.to_s }.sort
  puts "#{models}: #{actual.join(', ')}"
  problems = []
  problems << "unexpected inventory: #{(actual - EXPECTED.keys).join(', ')}" unless actual == EXPECTED.keys.sort
  EXPECTED.each do |name, digest|
    asset = models + name
    if asset.file? && !asset.symlink?
      hash = Digest::SHA256.file(asset.to_s).hexdigest
      puts "  #{name} #{hash}"
      problems << "wrong SHA for #{name}" unless hash == digest
    else
      problems << "missing or symlinked asset #{name}"
    end
  end
  Find.find(root.to_s) do |path|
    file = Pathname.new(path)
    next unless file.file?
    expected_path = EXPECTED.keys.any? { |name| file == models + name }
    if file.extname.downcase == '.tflite' && !expected_path
      problems << "unexpected TFLite file: #{file.relative_path_from(root)}"
    elsif (old = RETIRED[file.size]) && Digest::SHA256.file(path).hexdigest == old
      problems << "retired weights: #{file.relative_path_from(root)}"
    end
  end
  problems
end

app = Pathname.new(__dir__).parent.expand_path
declared = YAML.safe_load((app + 'pubspec.yaml').read).fetch('flutter').fetch('assets')
declared = declared.map { |entry| entry.is_a?(Hash) ? entry.fetch('path') : entry }
expected_keys = EXPECTED.keys.map { |name| "assets/models/#{name}" }
problems = []
model_declarations = declared.select { |key| key.start_with?('assets/models') || %w[assets assets/].include?(key) }
problems << "model declarations: #{model_declarations.join(', ')}" unless model_declarations.sort == expected_keys.sort
problems.concat(assert_inventory(app + 'assets', app + 'assets/models'))
ARGV.each do |input|
  root = Pathname.new(input).expand_path
  abort "missing build: #{root}" unless root.directory?
  asset_root = root.extname == '.app' ? root + 'Frameworks/App.framework/flutter_assets' : root
  problems.concat(assert_inventory(root, asset_root + 'assets/models'))
end
abort problems.uniq.join("\n") unless problems.empty?
puts 'PASS: exact YOLO26 primary and auxiliary models and manifests only.'
