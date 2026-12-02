# frozen_string_literal: true

require "danger/danger_core/environment_manager"
require "danger/danger_core/plugins/dangerfile_danger_plugin"

RSpec.describe Danger::Dangerfile::DSL, host: :github do
  let(:env) { stub_env }
  let(:dm) { testing_dangerfile(env) }

  describe "#import" do
    describe "#import_local" do
      it "supports exact paths" do
        dm.danger.import_plugin("spec/fixtures/plugins/example_exact_path.rb")

        expect { dm.example_exact_path }.to_not raise_error
        expect(dm.example_exact_path.echo).to eq("Hi there exact")
      end

      it "supports file globbing" do
        dm.danger.import_plugin("spec/fixtures/plugins/*globbing*.rb")

        expect(dm.example_globbing.echo).to eq("Hi there globbing")
      end

      it "not raises an error when calling a plugin that's a subclass of Plugin" do
        expect do
          dm.danger.import_plugin("spec/fixtures/plugins/example_not_broken.rb")
        end.not_to raise_error
      end

      it "raises an error when calling a plugin that's not a subclass of Plugin" do
        expect do
          dm.danger.import_plugin("spec/fixtures/plugins/example_broken.rb")
        end.to raise_error(RuntimeError, %r{spec/fixtures/plugins/example_broken.rb doesn't contain any valid danger plugin})
      end
    end

    describe "#import_url" do
      it "downloads a remote .rb file" do
        expect { dm.example_ping.echo }.to raise_error NoMethodError

        url = "https://krausefx.com/example_remote.rb"
        stub_request(:get, "https://krausefx.com/example_remote.rb").
          to_return(status: 200, body: File.read("spec/fixtures/plugins/example_echo_plugin.rb"))

        dm.danger.import_plugin(url)

        expect(dm.example_ping.echo).to eq("Hi there 🎉")
      end

      it "raises with the HTTP status when the download fails" do
        stub_request(:get, "https://krausefx.com/missing.rb").to_return(status: 404, body: "404: Not Found")

        expect do
          dm.danger.import_plugin("https://krausefx.com/missing.rb")
        end.to raise_error("Could not download https://krausefx.com/missing.rb: HTTP 404")
      end

      it "does not include the query string in the download error" do
        stub_request(:get, "https://gitlab.example.com/raw?private_token=secret").to_return(status: 404, body: "404 Not Found")

        expect do
          dm.danger.import_plugin("https://gitlab.example.com/raw?private_token=secret")
        end.to raise_error("Could not download https://gitlab.example.com/raw: HTTP 404")
      end

      it "does not include credentials from the user info in the download error" do
        stub_request(:get, %r{example\.com/plugin\.rb}).to_return(status: 404, body: "404 Not Found")

        expect do
          dm.danger.import_plugin("https://x-access-token:secret@example.com/plugin.rb")
        end.to raise_error("Could not download https://example.com/plugin.rb: HTTP 404")
      end

      it "rejects unencrypted plugins" do
        expect do
          dm.danger.import_plugin("http://unencrypted.org")
        end.to raise_error("URL is not https, for security reasons `danger` only supports encrypted requests")
      end
    end
  end

  describe "#import_dangerfile" do
    before do
      api_url = "https://api.github.com/repos/example/example/contents/Dangerfile?ref"
      api_url_custom = "https://api.github.com/repos/example/example/contents/path/to/Dangerfile?ref=custom-branch"

      download_url = "https://raw.githubusercontent.com/example/example/HEAD/Dangerfile"
      download_url_custom = "https://raw.githubusercontent.com/example/example/custom-branch/path/to/Dangerfile"
      mock_dangerfile = "message('OK')"

      stub_request(:get, api_url).to_return(status: 404)
      stub_request(:get, api_url_custom).to_return(status: 404)
      stub_request(:get, download_url).to_return(status: 200, body: mock_dangerfile)
      stub_request(:get, download_url_custom).to_return(status: 200, body: mock_dangerfile)
    end

    it "defaults to org/repo and warns of deprecation" do
      outer_dangerfile = "danger.import_dangerfile('example/example')"

      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:warnings]).to eq(["Use `import_dangerfile(github: 'example/example')` instead of `import_dangerfile 'example/example'`."])
      expect(dm.status_report[:messages]).to eq(["OK"])
    end

    it "github: 'repo/name'" do
      outer_dangerfile = "danger.import_dangerfile(github: 'example/example')"

      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:messages]).to eq(["OK"])
    end

    it "github: 'repo/name', branch: 'custom-branch', path: 'path/to/Dangerfile'" do
      outer_dangerfile = "danger.import_dangerfile(github: 'example/example', branch: 'custom-branch', path: 'path/to/Dangerfile')"

      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:messages]).to eq(["OK"])
    end

    it "github: 'repo/name', ref: 'custom-branch', path: 'path/to/Dangerfile'" do
      outer_dangerfile = "danger.import_dangerfile(github: 'example/example', ref: 'custom-branch', path: 'path/to/Dangerfile')"

      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:messages]).to eq(["OK"])
    end

    context "Gitlab", host: :gitlab do
      let(:env) { stub_env.merge("CI_MERGE_REQUEST_IID" => 42) }

      before do
        allow_any_instance_of(Danger::GitRepo).to receive(:origins).and_return("https://gitlab.com/author/repo.github.io.git")

        download_url = "https://gitlab.com/api/v4/projects/1/repository/files/Dangerfile/raw?private_token=a86e56d46ac78b&ref=master"
        download_url_custom = "https://gitlab.com/api/v4/projects/1/repository/files/path%2Fto%2FDangerfile/raw?private_token=a86e56d46ac78b&ref=custom-branch"
        mock_dangerfile = "message('OK')"

        stub_request(:get, download_url).to_return(status: 200, body: mock_dangerfile)
        stub_request(:get, download_url_custom).to_return(status: 200, body: mock_dangerfile)
      end

      it "gitlab: 'repo/name'" do
        outer_dangerfile = "danger.import_dangerfile(gitlab: 1)"

        dm.parse(Pathname.new("."), outer_dangerfile)
        expect(dm.status_report[:messages]).to eq(["OK"])
      end

      it "gitlab: 'repo/name', branch: 'custom-branch', path: 'path/to/Dangerfile'" do
        outer_dangerfile = "danger.import_dangerfile(gitlab: 1, branch: 'custom-branch', path: 'path/to/Dangerfile')"

        dm.parse(Pathname.new("."), outer_dangerfile)
        expect(dm.status_report[:messages]).to eq(["OK"])
      end

      it "github: 'repo/name' downloads the default branch from GitHub" do
        outer_dangerfile = "danger.import_dangerfile(github: 'example/example')"

        dm.parse(Pathname.new("."), outer_dangerfile)
        expect(dm.status_report[:messages]).to eq(["OK"])
      end

      it "github: 'repo/name', branch: 'custom-branch', path: 'path/to/Dangerfile' downloads from GitHub" do
        outer_dangerfile = "danger.import_dangerfile(github: 'example/example', branch: 'custom-branch', path: 'path/to/Dangerfile')"

        dm.parse(Pathname.new("."), outer_dangerfile)
        expect(dm.status_report[:messages]).to eq(["OK"])
      end
    end

    it "path: 'path'" do
      outer_dangerfile = "danger.import_dangerfile(path: 'foo/bar')"
      inner_dangerfile = "message('OK')"

      expect(File).to receive(:open).with(Pathname.new("foo/bar/Dangerfile"), "r:utf-8").and_return(inner_dangerfile)
      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:messages]).to eq(["OK"])
    end

    it "path: 'full_path'" do
      outer_dangerfile = "danger.import_dangerfile(path: 'foo/bar/baz.rb')"
      inner_dangerfile = "message('OK')"

      expected_path = "foo/bar/baz.rb"
      expect(File).to receive(:file?).with(expected_path).and_return(true)
      expect(File).to receive(:open).with(Pathname.new(expected_path), "r:utf-8").and_return(inner_dangerfile)
      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:messages]).to eq(["OK"])
    end

    it "gem: 'name'" do
      outer_dangerfile = "danger.import_dangerfile(gem: 'example')"
      inner_dangerfile = "message('OK')"

      expect(File).to receive(:open).with(Pathname.new("/gems/foo/bar/Dangerfile"), "r:utf-8").and_return(inner_dangerfile)
      expect(Gem::Specification).to receive_message_chain(:find_by_name, :gem_dir).and_return("/gems/foo/bar")

      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:messages]).to eq(["OK"])
    end

    it "resolves sibling imports inside a gem relative to its Dangerfile" do
      Dir.mktmpdir do |dir|
        gem_dir = File.join(dir, "rules")
        Dir.mkdir(gem_dir)
        Dir.mkdir(File.join(gem_dir, "commits"))
        File.write(File.join(gem_dir, "Dangerfile"), <<~RUBY)
          danger.import_dangerfile(path: "commits")
          danger.import_dangerfile(path: "reviews.rb")
        RUBY
        File.write(File.join(gem_dir, "commits", "Dangerfile"), "message 'commits'")
        File.write(File.join(gem_dir, "reviews.rb"), "message 'reviews'")
        File.write(File.join(dir, "project.rb"), "message 'project'")
        allow(Gem::Specification).to receive(:find_by_name).with("rules").and_return(double(gem_dir: gem_dir))

        dm.parse(Pathname.new(dir).join("Dangerfile"), <<~RUBY)
          danger.import_dangerfile(gem: "rules")
          danger.import_dangerfile(path: "project.rb")
        RUBY
        expect(dm.status_report[:messages]).to eq(%w(commits reviews project))
      end
    end

    it "keeps local imports in a downloaded Dangerfile relative to the working directory" do
      url = "https://example.com/Dangerfile"
      stub_request(:get, url).to_return(body: "danger.import_dangerfile(path: 'project')")
      allow(File).to receive(:open).and_call_original
      expect(File).to receive(:open).with(Pathname.new("project/Dangerfile"), "r:utf-8").and_return("message 'local'")

      dm.parse(Pathname.new("rules/Dangerfile"), "danger.import_dangerfile(url: '#{url}')")
      expect(dm.status_report[:messages]).to eq(["local"])
    end

    def in_project(files)
      dm # reads the git remote, so build it before leaving the repository
      Dir.mktmpdir do |dir|
        files.each do |name, content|
          file = File.join(dir, name)
          FileUtils.mkdir_p(File.dirname(file))
          File.write(file, content)
        end
        Dir.chdir(dir) { yield dir }
      end
    end

    def import_from_ci(code)
      dm.parse(Pathname.new("ci/Dangerfile"), code)
      dm.status_report[:messages]
    end

    it "resolves imports next to a Dangerfile given by a relative path" do
      in_project("ci/rules.rb" => "message 'sibling'", "rules.rb" => "message 'root'") do
        expect(import_from_ci("danger.import_dangerfile(path: 'rules.rb')")).to eq(["sibling"])
      end
    end

    it "falls back to the working directory when nothing is next to the importer" do
      in_project("ci/rules/Dangerfile" => "message 'from root'") do
        expect(import_from_ci("danger.import_dangerfile(path: 'ci/rules')")).to eq(["from root"])
      end
    end

    it "leaves an absolute path unchanged" do
      in_project("shared.rb" => "message 'absolute'") do |dir|
        code = "danger.import_dangerfile(path: #{File.join(dir, 'shared.rb').inspect})"
        expect(import_from_ci(code)).to eq(["absolute"])
      end
    end

    it "finds siblings after the Dangerfile changes directory" do
      in_project("ci/rules.rb" => "message 'sibling'", "other/.keep" => "") do
        code = "Dir.chdir('other') { danger.import_dangerfile(path: 'rules.rb') }"
        expect(import_from_ci(code)).to eq(["sibling"])
      end
    end

    it "restores the importing Dangerfile when an import raises" do
      in_project("ci/broken/Dangerfile" => "raise 'boom'", "ci/rules.rb" => "message 'sibling'") do
        code = <<~DANGERFILE
          begin
            danger.import_dangerfile(path: "broken")
          rescue Danger::DSLError
          end
          danger.import_dangerfile(path: "rules.rb")
        DANGERFILE
        expect(import_from_ci(code)).to eq(["sibling"])
      end
    end

    it "url: 'url'" do
      outer_dangerfile = "danger.import_dangerfile(url: 'https://raw.githubusercontent.com/example/example/HEAD/Dangerfile')"

      dm.parse(Pathname.new("."), outer_dangerfile)
      expect(dm.status_report[:messages]).to eq(["OK"])
    end
  end

  describe "#scm_provider" do
    context "GitHub", host: :github do
      it "is `:github`" do
        with_git_repo(origin: "git@github.com:artsy/eigen") do
          expect(dm.danger.scm_provider).to eq(:github)
        end
      end
    end

    context "GitLab", host: :gitlab do
      let(:env) { stub_env.merge("CI_MERGE_REQUEST_IID" => 42) }

      it "is `:gitlab`" do
        with_git_repo(origin: "git@gitlab.com:k0nserv/danger-test.git") do
          expect(dm.danger.scm_provider).to eq(:gitlab)
        end
      end
    end

    context "Bitbucket Server", host: :bitbucket_server do
      it "is `:bitbucket_server`" do
        with_git_repo(origin: "git@stash.example.com:artsy/eigen") do
          expect(dm.danger.scm_provider).to eq(:bitbucket_server)
        end
      end
    end

    context "VSTS", host: :vsts do
      it "is `:vsts`" do
        with_git_repo(origin: "https://artsy.visualstudio.com/artsy/_git/eigen") do
          expect(dm.danger.scm_provider).to eq(:vsts)
        end
      end
    end
  end
end
