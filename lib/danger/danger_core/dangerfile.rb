# frozen_string_literal: true

# So much was ripped direct from CocoaPods-Core - thanks!

require "ripper"
require "danger/danger_core/dangerfile_dsl"
require "danger/danger_core/standard_error"
require "danger/danger_core/message_aggregator"

require "danger/danger_core/plugins/dangerfile_messaging_plugin"
require "danger/danger_core/plugins/dangerfile_danger_plugin"
require "danger/danger_core/plugins/dangerfile_git_plugin"
require "danger/danger_core/plugins/dangerfile_github_plugin"
require "danger/danger_core/plugins/dangerfile_gitlab_plugin"
require "danger/danger_core/plugins/dangerfile_bitbucket_server_plugin"
require "danger/danger_core/plugins/dangerfile_bitbucket_cloud_plugin"
require "danger/danger_core/plugins/dangerfile_vsts_plugin"
require "danger/danger_core/plugins/dangerfile_local_only_plugin"

module Danger
  class Dangerfile
    include Danger::Dangerfile::DSL

    attr_accessor :env, :verbose, :plugins, :ui

    # @return [Pathname] the path where the Dangerfile was loaded from. It is nil
    #         if the Dangerfile was generated programmatically.
    #
    attr_accessor :defined_in_file

    # @!visibility private
    # Working directory when evaluation of the current Dangerfile started.
    attr_reader :evaluation_directory

    # @return [String] a string useful to represent the Dangerfile in a message
    #         presented to the user.
    #
    def to_s
      "Dangerfile"
    end

    # These are the classes that are allowed to also use method_missing
    # in order to provide broader plugin support
    def self.core_plugin_classes
      [DangerfileMessagingPlugin]
    end

    # The ones that everything would break without
    def self.essential_plugin_classes
      [DangerfileMessagingPlugin, DangerfileGitPlugin, DangerfileDangerPlugin, DangerfileGitHubPlugin, DangerfileGitLabPlugin, DangerfileBitbucketServerPlugin, DangerfileBitbucketCloudPlugin, DangerfileVSTSPlugin, DangerfileLocalOnlyPlugin]
    end

    # Both of these methods exist on all objects
    # http://ruby-doc.org/core-2.2.3/Kernel.html#method-i-warn
    # http://ruby-doc.org/core-2.2.3/Kernel.html#method-i-fail
    # However, as we're using using them in the DSL, they won't
    # get method_missing called correctly without overriding them.

    def warn(*args, **kargs, &blk)
      method_missing(:warn, *args, **kargs, &blk)
    end

    def fail(*args, **kargs, &blk)
      method_missing(:fail, *args, **kargs, &blk)
    end

    # When an undefined method is called, we check to see if it's something
    # that the core DSLs have, then starts looking at plugins support.

    def method_missing(method_sym, *arguments, **keyword_arguments, &_block)
      @core_plugins.each do |plugin|
        if plugin.public_methods(false).include?(method_sym)
          if keyword_arguments.empty?
            return plugin.send(method_sym, *arguments)
          else
            return plugin.send(method_sym, *arguments, **keyword_arguments)
          end
        end
      end

      host = REQUEST_SOURCE_PLUGIN_HOSTS[method_sym]
      if host && arguments.empty? && keyword_arguments.empty?
        raise NameError.new("`#{method_sym}` is only available for #{host}, so it is not defined with `danger dry_run` or on other hosts. Guard its use with `if defined?(#{method_sym})`.", method_sym)
      end

      super
    end

    REQUEST_SOURCE_PLUGIN_HOSTS = {
      github: "GitHub pull requests",
      gitlab: "GitLab merge requests",
      bitbucket_cloud: "Bitbucket Cloud pull requests",
      bitbucket_server: "Bitbucket Server pull requests",
      vsts: "Azure DevOps pull requests"
    }.freeze
    private_constant :REQUEST_SOURCE_PLUGIN_HOSTS

    # cork_board not being set comes from plugins #585
    def initialize(env_manager, cork_board = nil)
      @plugins = {}
      @core_plugins = []
      @ui = cork_board || Cork::Board.new(silent: false, verbose: false)

      # Triggers the core plugins
      @env = env_manager

      # Triggers local plugins from the root of a project
      Dir["./danger_plugins/*.rb"].each do |file|
        require File.expand_path(file)
      end

      refresh_plugins if env_manager.pr?
    end

    # Iterate through available plugin classes and initialize them with
    # a reference to this Dangerfile
    def refresh_plugins
      plugins = Plugin.all_plugins
      plugins.each do |klass|
        next if klass.respond_to?(:singleton_class?) && klass.singleton_class?

        plugin = klass.new(self)
        next if plugin.nil? || @plugins[klass]

        name = plugin.class.instance_name
        self.class.send(:attr_reader, name)
        instance_variable_set("@#{name}", plugin)

        @plugins[klass] = plugin
        @core_plugins << plugin if self.class.core_plugin_classes.include? klass
      end
    end
    alias init_plugins refresh_plugins

    def core_dsl_attributes
      @core_plugins.map { |plugin| { plugin: plugin, methods: plugin.public_methods(false) } }
    end

    def external_dsl_attributes
      plugins.values.reject { |plugin| @core_plugins.include? plugin }.map { |plugin| { plugin: plugin, methods: plugin.public_methods(false) } }
    end

    def method_values_for_plugin_hashes(plugin_hashes)
      plugin_hashes.flat_map do |plugin_hash|
        plugin = plugin_hash[:plugin]
        methods = plugin_hash[:methods].select { |name| plugin.method(name).parameters.empty? }

        methods.map do |method|
          [method.to_s, method_value_for_plugin(plugin, method)]
        end
      end
    end

    def method_value_for_plugin(plugin, method)
      # Methods of other plugins can have side effects, such as running a linter or posting a comment.
      return "[Not Called]" unless self.class.essential_plugin_classes.include?(plugin.class)

      case method
      when :api
        "Octokit::Client"
      when :pr_json, :mr_json
        "[Skipped JSON]"
      when :pr_diff, :mr_diff, :diff
        "[Skipped Diff]"
      else
        value = plugin.send(method)
        value = wrap_text(value.encode("utf-8")) if value.kind_of?(String)
        # So that we either have one value per row
        # or we have [] for an empty array
        value = value.join("\n") if value.kind_of?(Array) && value.count > 0
        value
      end
    rescue StandardError => e
      "[#{e.class}]"
    end

    # Iterates through the DSL's attributes, and table's the output
    def print_known_info
      rows = []
      rows += method_values_for_plugin_hashes(core_dsl_attributes)
      rows << ["---", "---"]
      rows += method_values_for_plugin_hashes(external_dsl_attributes)
      rows << ["---", "---"]
      rows << ["SCM", env.scm.class]
      rows << ["Source", env.ci_source.class]
      rows << ["Requests", env.request_source.class]
      rows << ["Base Commit", env.meta_info_for_base]
      rows << ["Head Commit", env.meta_info_for_head]

      params = {}
      params[:rows] = rows.each { |current| current[0] = current[0].yellow }
      params[:title] = "Danger v#{Danger::VERSION}\nDSL Attributes".green

      ui.section("Info:") do
        ui.puts
        table = Terminal::Table.new(params)
        table.align_column(0, :right)
        ui.puts table
        ui.puts
      end
    end

    # Parses the file at a path, optionally takes the content of the file for DI
    #
    def parse(path, contents = nil)
      print_known_info if verbose

      contents ||= File.open(path, "r:utf-8", &:read)

      # Work around for Rubinius incomplete encoding in 1.9 mode
      if contents.respond_to?(:encoding) && contents.encoding.name != "UTF-8"
        contents.encode!("UTF-8")
      end

      sanitised_contents = sanitise_smart_quotes(contents)
      if sanitised_contents != contents
        changed_lines = contents.lines.zip(sanitised_contents.lines).each_with_index.reject { |(line, sanitised_line), _| line == sanitised_line }.map { |_, index| index + 1 }
        contents = sanitised_contents
        ui.puts "Your #{path.basename} has had smart quotes sanitised on #{changed_lines.one? ? 'line' : 'lines'} #{changed_lines.join(', ')}. " \
          "To avoid issues in the future, you should not use " \
          "TextEdit for editing it. If you are not using TextEdit, " \
          "you should turn off smart quotes in your editor of choice.".red
      end

      if calls_puts?(contents)
        ui.puts "You used `puts` in your Dangerfile. To print out text to GitHub use `message` instead"
      end

      previous_directory = @evaluation_directory
      @evaluation_directory = Dir.pwd
      self.defined_in_file = path
      instance_eval do
        # rubocop:disable Lint/RescueException

        eval_file(contents, path)
      rescue Exception => e
        message = "Invalid `#{path.basename}` file: #{e.message}"
        raise DSLError.new(message, path, e.backtrace, contents)

        # rubocop:enable Lint/RescueException
      ensure
        @evaluation_directory = previous_directory
      end
    end

    def print_results
      status = status_report
      violations = violation_report
      return if (violations[:errors] + violations[:warnings] + violations[:messages] + status[:markdowns]).count.zero?

      ui.section("Results:") do
        %i(errors warnings messages).each do |key|
          formatted = "#{key.to_s.capitalize}:"
          title = case key
                  when :errors
                    formatted.red
                  when :warnings
                    formatted.yellow
                  else
                    formatted
                  end
          rows = violations[key].uniq
          print_list(title, rows)
        end

        if status[:markdowns].count > 0
          ui.title("Markdown:") do
            status[:markdowns].each do |current_markdown|
              ui.puts "#{current_markdown.file}\#L#{current_markdown.line}" if current_markdown.file && current_markdown.line
              ui.puts current_markdown.message
            end
          end
        end
      end
    end

    def failed?
      violation_report[:errors].count > 0
    end

    def post_results(danger_id, new_comment, remove_previous_comments)
      violations = violation_report
      report = {
          warnings: violations[:warnings].uniq,
          errors: violations[:errors].uniq,
          messages: violations[:messages].uniq,
          markdowns: status_report[:markdowns].uniq,
          danger_id: danger_id
      }

      if env.request_source.respond_to?(:update_pr_by_line!) && ENV["DANGER_MESSAGE_AGGREGATION"]
        env.request_source.update_pr_by_line!(message_groups: MessageAggregator.aggregate(**report),
                                              new_comment: new_comment,
                                              remove_previous_comments: remove_previous_comments,
                                              danger_id: report[:danger_id])
      else
        env.request_source.update_pull_request!(
          **report,
          new_comment: new_comment,
          remove_previous_comments: remove_previous_comments
        )
      end
    end

    def setup_for_running(base_branch, head_branch)
      env.ensure_danger_branches_are_setup
      env.scm.diff_for_folder(".", from: base_branch, to: head_branch, lookup_top_level: true)
    end

    def run(base_branch, head_branch, dangerfile_path, danger_id, new_comment, remove_previous_comments, report_results = true)
      # Setup internal state
      init_plugins
      env.fill_environment_vars

      begin
        # Sets up the git environment
        setup_for_running(base_branch, head_branch)

        # Parse the local Dangerfile
        parse(Pathname.new(dangerfile_path))

        # Push results to the API
        # Pass along the details of the run to the request source
        # to send back to the code review site.
        post_results(danger_id, new_comment, remove_previous_comments) if report_results

        # Print results in the terminal
        print_results
      rescue DSLError => e
        # Push exception to the API and re-raise
        post_exception(e, danger_id, new_comment) unless danger_id.nil?
        raise
      ensure
        # Makes sure that Danger specific git branches are cleaned
        env.clean_up
      end

      failed?
    end

    private

    # Whether the code calls `puts` without a receiver. Comments, strings and
    # names that only contain the word, such as `inputs`, do not count.
    def calls_puts?(contents)
      nodes = [Ripper.sexp(contents)]
      until nodes.empty?
        node = nodes.pop
        next unless node.kind_of?(Array)
        return true if %i(command fcall vcall).include?(node[0]) && node[1][1] == "puts"

        nodes.concat(node)
      end
      false
    end

    # Replaces smart quotes used as Ruby quotes, keeping the ones inside strings and comments.
    def sanitise_smart_quotes(contents)
      tokens = Ripper.lex(contents)
      # Fall back to replacing everywhere if the tokens do not add up to the source.
      return contents.tr("“”‘’‛", %(""''')) unless tokens.map { |token| token[2] }.join == contents

      sanitised = tokens.map do |_position, type, token, _state|
        %i(on_tstring_content on_comment on_embdoc).include?(type) ? token : token.tr("“”‘’‛", %(""'''))
      end.join
      return sanitised if sanitised == contents

      # Smart quotes used as delimiters can shift where Ripper thinks a string starts, so string contents are unreliable here: replace everywhere.
      return contents.tr("“”‘’‛", %(""''')) if tokens.any? { |_position, type, token, _state| type == :on_tstring_content && token.count("“”‘’‛").positive? }

      # Keeping smart quotes as string content can leave the file unparseable (e.g. `“Don't”`), so fall back to replacing everywhere.
      Ripper.sexp(sanitised).nil? ? contents.tr("“”‘’‛", %(""''')) : sanitised
    end

    def eval_file(contents, path)
      eval(contents, nil, path.to_s) # rubocop:disable Security/Eval
    end

    def print_list(title, rows)
      unless rows.empty?
        ui.title(title) do
          rows.each do |row|
            if row.file && row.line
              path = "#{row.file}\#L#{row.line}: "
            else
              path = ""
            end

            ui.puts("- [ ] #{path}#{row.message}")
          end
        end
      end
    end

    def wrap_text(text, width = 80)
      text.gsub(/.{,#{width}}/) do |line|
        line.strip!
        "#{line}\n"
      end
    end

    def post_exception(ex, danger_id, new_comment)
      return if ENV["DANGER_DO_NOT_POST_INVALID_DANGERFILE_ERROR"]
      return if danger_id.nil?

      env.request_source.update_pull_request!(
        danger_id: danger_id,
        new_comment: new_comment,
        markdowns: [ex.to_markdown]
      )
    end
  end
end
