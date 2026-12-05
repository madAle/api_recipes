# frozen_string_literal: true

require 'digest'

module ApiRecipes
  module Internals
    # A portable recipe: a file with one api that is only data, written by
    # someone else. It is never evaluated with ERB, it is read as plain YAML,
    # and it must say its name and its version under the key `recipe`.
    class Recipe
      MAX_BYTES = 1_048_576
      SUFFIX = '.recipe.yml'
      FORMATS = [1, 2].freeze
      # The format that knows {*name}.
      SEGMENTS_FORMAT = 2
      NAME = /\A[a-z0-9_][a-z0-9_-]{0,63}\z/
      VERSION = /\A[0-9A-Za-z]+(?:\.[0-9A-Za-z]+)*\z/
      MAX_VERSION = 32
      KEYS = %w[name version format summary homepage].freeze
      HOMEPAGE = %r{\Ahttps?://[!-~]+\z}
      MAX_TEXT = 200
      # What keeps the cost of compiling a recipe in proportion to its size.
      MAX_LENGTH = 2_000
      MAX_ENDPOINTS = 10_000
      MAX_PATH = 4_000
      MAX_SENT = 100_000
      SENT_KEYS = %w[default_headers default_params].freeze
      WHOLE_HOST = /\A\{[A-Za-z_]\w*\}\z/
      FIXED_END = /\A\.[A-Za-z0-9]/

      class << self
        # The recipe in the file at path. Raises RecipeFileError, which names
        # the file. With compile: false the rules of the gem for an api are
        # left to whoever compiles the result.
        def read(path, compile: true)
          text, file_name = read_text(path)
          new(text, path, file_name: file_name, compile: compile)
        end

        # The recipe written in text. where names it in the errors.
        def parse(text, where, file_name: nil, compile: true)
          new(text, where, file_name: file_name, compile: compile)
        end

        # The apis of the files, as { name => options }. Each file must be in
        # the recipes.lock of its folder with the checksum it has now, and is
        # not parsed otherwise. taken: the names that other sources define.
        # Every problem is reported, in one ConfigurationError.
        def load_all(paths, taken: [])
          errors = []
          locks = {}
          apis = {}
          paths.each do |path|
            recipe = load_one(path, locks)
            name = recipe.apis.keys.first
            if taken.include?(name)
              raise RecipeFileError.new(path, "the api '#{name}' is already defined by apis_configs: " \
                                              'a recipe never takes the place of an api')
            end
            raise RecipeFileError.new(path, "the api '#{name}' is already given by another recipe file") if apis.key?(name)

            apis.merge!(recipe.apis)
          rescue ConfigurationError => e
            errors.concat(e.errors)
          end
          raise ConfigurationError.new(errors) unless errors.empty?

          apis
        end

        def digest(text) = Digest::SHA256.hexdigest(text)

        # The text of the file at path and the name of the file. The text is
        # read as bytes and tagged as UTF-8; no more than the limit is read.
        def read_text(path)
          unless (path.is_a?(String) || path.is_a?(Pathname)) && !path.to_s.include?("\0")
            raise ConfigurationError.new(['recipes_paths: every path must be a String or a Pathname, without null bytes'])
          end

          full = File.expand_path(path)
          file_name = File.basename(full)
          unless file_name.end_with?(SUFFIX)
            raise RecipeFileError.new(path, "is not called NAME#{SUFFIX}: only portable recipes go in recipes_paths")
          end
          raise RecipeFileError.new(path, 'file not found') unless File.exist?(full)
          raise RecipeFileError.new(path, 'is not a file') unless File.file?(full)

          text = File.open(full, 'rb') { |file| file.read(MAX_BYTES + 1) } || +''
          raise RecipeFileError.new(path, "is larger than #{MAX_BYTES} bytes") if text.bytesize > MAX_BYTES

          [text.force_encoding(Encoding::UTF_8), file_name]
        rescue SystemCallError => e
          raise RecipeFileError.new(path, "cannot read file (#{e.class.name.split('::').last})")
        end

        private

        def load_one(path, locks)
          text, file_name = read_text(path)
          directory = File.dirname(File.expand_path(path))
          lock = locks[directory] ||= RecipeLock.read(directory)
          problem = lock.problem_for(file_name.delete_suffix(SUFFIX), digest(text))
          raise RecipeFileError.new(path, "#{problem} `api_recipes install #{path}`") if problem

          new(text, path, file_name: file_name, compile: false)
        end
      end

      # name and version are text; apis is { name => options } as the compiler
      # takes it; definition is the compiled api, or nil with compile: false.
      attr_reader :name, :version, :apis, :definition, :text, :sha256

      def initialize(text, where, file_name: nil, compile: true)
        @where = where
        @text = text
        @sha256 = self.class.digest(text)
        refuse('contains <%: a recipe is never evaluated with ERB, and must not hold text that ERB would run') if text.include?('<%')
        data = plain_data(text)
        refused = text_problem(data)
        refuse(refused) if refused
        name, options = one_api(data)
        problems = name_problems(name, file_name) + recipe_problems(name, options['recipe']) +
                   verify_with_problems(name, options) + host_problems(options['host']) + size_problems(options) +
                   segments_problems(options)
        refuse(problems) unless problems.empty?

        @name = name
        @version = options['recipe']['version']
        @apis = compiled { Compiler.normalize({ name => options }, :options_map) }
        @definition = compiled { Compiler.compile_all(@apis).values.first } if compile
        freeze
      end

      private

      def refuse(reasons) = raise(RecipeFileError.new(@where, reasons))

      def compiled
        yield
      rescue ConfigurationError => e
        refuse(e.errors)
      end

      def plain_data(text)
        PlainYaml.load(text, max_bytes: MAX_BYTES)
      rescue PlainYaml::Refused => e
        refuse(e.message)
      end

      # Why the first name or value, at any depth, that is not short visible
      # text is refused; nil when every one is.
      def text_problem(value)
        case value
        when String
          if value.match?(PlainYaml::UNPRINTABLE)
            "#{PlainYaml.label(value)}: contains a character that is not printed (a control or a format character): " \
              'a recipe holds visible text only'
          elsif value.length > MAX_LENGTH
            "#{PlainYaml.label(value)}...: a name or a value of a recipe has at most #{MAX_LENGTH} characters"
          end
        when Array then value.each { |item| (found = text_problem(item)) && (return found) } && nil
        when Hash then value.each { |key, item| (found = text_problem(key) || text_problem(item)) && (return found) } && nil
        end
      end

      # The endpoints are counted, those that `resource` adds among them, and
      # the path of each is measured with the paths above it: every endpoint
      # keeps its whole path.
      def size_problems(options)
        count = 0
        longest = 0
        held = 0
        # taken: how many headers and how many parameters the endpoints above
        # give. An endpoint that adds some holds them with its own.
        walk = lambda do |endpoints, above, taken|
          next unless endpoints.is_a?(Hash)

          endpoints.each do |name, child|
            count += 1
            own = child.is_a?(Hash) && child['path'].is_a?(String) ? child['path'] : name
            length = above + own.length + 1
            longest = length if length > longest
            next unless child.is_a?(Hash)

            given = SENT_KEYS.each_with_index.map do |key, index|
              added = child[key].is_a?(Hash) ? child[key].size : 0
              held += taken[index] + added unless added.zero?
              taken[index] + added
            end
            written = child['endpoints']
            generated(child['resource'], written).each do |path|
              count += 1
              longest = [longest, length + path.length + 1].max
            end
            walk.call(written, length, given)
          end
        end
        walk.call(options['endpoints'], options['base_url'].to_s.length, [0, 0])
        problems = []
        if held > MAX_SENT
          problems << "its endpoints hold #{held} headers and parameters, counting for each endpoint those of the " \
                      "endpoints above it: a recipe has at most #{MAX_SENT}"
        end
        problems << "has #{count} endpoints: a recipe has at most #{MAX_ENDPOINTS}" if count > MAX_ENDPOINTS
        problems << "the path of an endpoint, with the paths above it, has at most #{MAX_PATH} characters" if longest > MAX_PATH
        problems
      end

      # The paths of the endpoints that a value of `resource` adds and that
      # are not written by hand as well.
      def generated(resource, written)
        names = Compiler.resource_names(resource) || []
        names -= written.keys.map { |name| name.to_s.to_sym } if written.is_a?(Hash)
        names.map { |name| Compiler::RESOURCE[name][:path] }
      end

      def one_api(data)
        refuse('file is empty') if data.nil?
        refuse('must contain one api: a mapping from its name to its options') unless data.is_a?(Hash)
        unless data.size == 1
          refuse("must contain one api, but it has #{data.size}: #{data.keys.first(5).map { |key| PlainYaml.label(key) }.join(', ')}")
        end
        name, options = data.first
        refuse("the api '#{PlainYaml.label(name)}' must be a mapping of options") unless options.is_a?(Hash)

        [name, options]
      end

      def name_problems(name, file_name)
        unless NAME.match?(name)
          return ["the api name '#{PlainYaml.label(name)}' must be made of lowercase letters, digits, - and _, " \
                  'at most 64, and must not start with -']
        end
        return [] if file_name.nil? || file_name == "#{name}#{SUFFIX}"

        ["the file must be called #{name}#{SUFFIX}, after its api"]
      end

      def recipe_problems(name, recipe)
        return ['the key recipe is required, with name and version'] unless recipe.is_a?(Hash)

        problems = (recipe.keys - KEYS).reject { |key| Compiler::IGNORED_KEY.match?(key) }.map do |key|
          "recipe: unknown key '#{PlainYaml.label(key)}'"
        end
        problems << "recipe.name must be '#{name}', the name of the api" unless recipe['name'] == name
        problems.concat(version_problems(recipe['version']))
        unless recipe['format'].nil? || FORMATS.include?(recipe['format'])
          problems << "recipe.format #{PlainYaml.label(recipe['format'])} is not known to this version of api_recipes " \
                      "(it knows #{FORMATS.join(' and ')}): update the gem"
        end
        summary = recipe['summary']
        unless summary.nil? || (summary.is_a?(String) && summary.length <= MAX_TEXT)
          problems << "recipe.summary must be text, at most #{MAX_TEXT} characters"
        end
        homepage = recipe['homepage']
        unless homepage.nil? || (homepage.is_a?(String) && homepage.length <= MAX_TEXT && HOMEPAGE.match?(homepage))
          problems << 'recipe.homepage must be an http or https address, without spaces'
        end
        problems
      end

      def version_problems(version)
        return ['recipe.version is required'] if version.nil?
        return ['recipe.version must be text: write it between quotes'] unless version.is_a?(String)
        return [] if version.length <= MAX_VERSION && VERSION.match?(version)

        ["recipe.version must be made of digits, letters and dots, at most #{MAX_VERSION} characters"]
      end

      # verify_with names a method of the application: a recipe cannot ask for it.
      def verify_with_problems(name, options, location = '')
        problems = []
        if options.key?('verify_with')
          problems << "#{location}verify_with is not allowed in a recipe: add it in your code, with " \
                      "`api :#{name}, verify_with: ...`"
        end
        endpoints = options['endpoints']
        return problems unless endpoints.is_a?(Hash)

        endpoints.each do |child, child_options|
          next unless child_options.is_a?(Hash)

          problems.concat(verify_with_problems(name, child_options, "#{location}endpoints.#{PlainYaml.label(child)}."))
        end
        problems
      end

      # A {*name} spans several segments, and a version of the gem that knows
      # only format 1 would send it as text: such a recipe declares format 2,
      # so that an older version refuses it. A \{*name} is text and asks
      # for nothing.
      def segments_problems(options)
        recipe = options['recipe']
        return [] unless recipe.is_a?(Hash) && [nil, 1].include?(recipe['format'])
        return [] unless segments_variable?(options['base_url']) || segments_in_paths?(options['endpoints'])

        ["uses {*name} in its base_url or in the path of an endpoint: write recipe.format: #{SEGMENTS_FORMAT}, " \
         'so that an older api_recipes refuses it']
      end

      def segments_in_paths?(endpoints)
        return false unless endpoints.is_a?(Hash)

        endpoints.each_value.any? do |options|
          options.is_a?(Hash) && (segments_variable?(options['path']) || segments_in_paths?(options['endpoints']))
        end
      end

      def segments_variable?(value) = value.is_a?(String) && PathTemplate.segments_variable?(value)

      # A variable can be the whole host, or stand before fixed text that
      # starts with a dot: its value never decides where the host ends.
      def host_problems(host)
        return ['host is required'] if host.nil?
        return [] unless host.is_a?(String) && host.match?(Template::VARIABLE)
        return [] if WHOLE_HOST.match?(host) || FIXED_END.match?(host.rpartition(Template::VARIABLE).last)

        ["host: a variable must be the whole host or stand before fixed text that starts with a dot, as in " \
         "'{shop}.example.com': here a variable would decide where the host ends"]
      end
    end
  end
end
