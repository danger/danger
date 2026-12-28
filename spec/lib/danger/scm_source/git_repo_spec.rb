# frozen_string_literal: true

require "danger/scm_source/git_repo"

RSpec.describe Danger::GitRepo, host: :github do
  describe "#exec" do
    it "run command with our env set" do
      git_repo = described_class.new
      allow(git_repo).to receive(:default_env) { Hash("GIT_EXEC_PATH" => "git-command-path") }
      result = git_repo.exec("--exec-path")

      expect(result).to match(/git-command-path/)
    end

    it "runs git with an English locale even when LC_ALL and LANGUAGE are set" do
      ENV["LC_ALL"] = "de_DE.UTF-8"
      ENV["LANGUAGE"] = "de"
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git config alias.show-env "!env"`

          result = described_class.new.exec("show-env").lines.map(&:chomp)

          expect(result).to include("LANG=en_US.UTF-8", "LC_ALL=en_US.UTF-8", "LANGUAGE=en_US:en")
        end
      end
    end
  end

  describe "#exec output encoding" do
    def exec_show(content)
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          File.binwrite("file.txt", content)
          `git add file.txt`

          described_class.new.exec("show :file.txt")
        end
      end
    end

    it "is UTF-8 when the host locale is not" do
      expect(Encoding.default_external).to eq Encoding::US_ASCII
      expect(exec_show("caf\u00e9")).to eq "caf\u00e9"
    end

    it "replaces invalid bytes instead of raising" do
      expect(exec_show("caf\xE9 ".b)).to eq "caf\uFFFD"
    end
  end

  describe "#origins" do
    it "returns the fetch URL of origin with a non-English locale" do
      ENV["LC_ALL"] = "de_DE.UTF-8"
      ENV["LANGUAGE"] = "de"
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git remote add origin git@github.com:danger/danger.git`

          expect(described_class.new.origins).to eq("git@github.com:danger/danger.git")
        end
      end
    end
  end

  describe "#diff_for_folder" do
    it "fetches if cannot find commits, raises if still can't find after fetched" do
      with_git_repo do |dir|
        @dm = testing_dangerfile

        allow(@dm.env.scm).to receive(:exec).and_return("")
        # This is the thing we care about
        allow(@dm.env.scm).to receive(:exec).with("fetch")

        expect do
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")
        end.to raise_error(RuntimeError, /doesn't exist/)
      end
    end

    it "passes commits count in branch to git log" do
      with_git_repo do |dir|
        @dm = testing_dangerfile
        repository = Git.open(dir)
        allow(Git).to receive(:open).with(dir).and_return(repository)

        expect(repository).to receive(:log).with(1).and_call_original

        @dm.env.scm.diff_for_folder(dir)
      end
    end

    it "extends the repository class used by the installed git gem" do
      repository_class = defined?(Git::Base) && Git::Base.kind_of?(Class) ? Git::Base : Git::Repository

      expect(repository_class.ancestors).to include(Danger::GitRepo::MergeBase)
      expect(repository_class.instance_method(:merge_base).owner).to eq(Danger::GitRepo::MergeBase)
    end

    it "assumes the requested folder is the top level git folder by default" do
      with_git_repo do |dir|
        @dm = testing_dangerfile
        expect do
          @dm.env.scm.diff_for_folder("#{dir}/subdir")
        end.to raise_error(ArgumentError, /is not the top level git directory/)
      end
    end

    it "looks up the top level git folder when requested" do
      with_git_repo do |dir|
        @dm = testing_dangerfile
        expect do
          @dm.env.scm.diff_for_folder("#{dir}/subdir", lookup_top_level: true)
        end.not_to raise_error
      end
    end
  end

  describe "Return Types" do
    it "#modified_files returns a FileList object" do
      with_git_repo do |dir|
        @dm = testing_dangerfile
        @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

        expect(@dm.git.modified_files.class).to eq(Danger::FileList)
      end
    end

    it "#added_files returns a FileList object" do
      with_git_repo do |dir|
        @dm = testing_dangerfile
        @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

        expect(@dm.git.added_files.class).to eq(Danger::FileList)
      end
    end

    it "#deleted_files returns a FileList object" do
      with_git_repo do |dir|
        @dm = testing_dangerfile
        @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

        expect(@dm.git.deleted_files.class).to eq(Danger::FileList)
      end
    end
  end

  describe "with files" do
    it "handles adding a new file to a git repo" do
      with_git_repo do |dir|
        @dm = testing_dangerfile
        @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

        expect(@dm.git.added_files).to eq(Danger::FileList.new(["file2"]))
        expect(@dm.git.diff_for_file("file2")).not_to be_nil
      end
    end

    it "handles file deletions as expected" do
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git remote add origin git@github.com:danger/danger.git`
          File.open("#{dir}/file", "w") { |file| file.write("hi\n\nfb\nasdasd") }
          `git add .`
          `git commit --no-gpg-sign -m "ok"`
          `git checkout -b new --quiet`
          File.delete("#{dir}/file")
          `git add . --all`
          `git commit --no-gpg-sign -m "another"`

          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")
          expect(@dm.git.deleted_files).to eq(Danger::FileList.new(["file"]))
        end
      end
    end

    it "handles modified as expected" do
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git remote add origin git@github.com:danger/danger.git`
          File.open("#{dir}/file", "w") { |file| file.write("hi\n\nfb\nasdasd") }
          `git add .`
          `git commit --no-gpg-sign -m "ok"`
          `git checkout -b new --quiet`
          File.open("#{dir}/file", "a") { |file| file.write("ok\nmorestuff") }
          `git add .`
          `git commit --no-gpg-sign -m "another"`

          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

          # Need to compact here because c50713a changes make AppVeyor fail
          expect(@dm.git.modified_files.compact).to eq(Danger::FileList.new(["file"]))
        end
      end
    end

    it "handles moved files as expected" do
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          subfolder = "subfolder"

          `git init -b master`
          `git config diff.renames true`
          `git remote add origin git@github.com:danger/danger.git`
          File.open("#{dir}/file", "w") { |file| file.write("hi\n\nfb\nasdasd") }
          `git add .`
          `git commit --no-gpg-sign -m "ok"`
          `git checkout -b new --quiet`
          `mkdir "#{subfolder}"`
          `git mv file "#{subfolder}"`
          `git commit --no-gpg-sign -m "another"`

          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

          # Need to compact here because c50713a changes make AppVeyor fail
          expect(@dm.git.modified_files.compact).to eq(Danger::FileList.new(["file"]))
          expect(@dm.git.diff_for_file("file")).not_to be_nil
        end
      end
    end
  end

  describe "lines of code" do
    it "handles code insertions as expected" do
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git remote add origin git@github.com:danger/danger.git`
          File.open("#{dir}/file", "w") { |file| file.write("hi\n\nfb\nasdasd") }
          `git add .`
          `git commit --no-gpg-sign -m "ok"`

          `git checkout -b new --quiet`
          File.open("#{dir}/file", "a") { |file| file.write("hi\n\najsdha") }
          `git add .`
          `git commit --no-gpg-sign -m "another"`

          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

          expect(@dm.git.insertions).to eq(3)
        end
      end
    end

    it "handles code deletions as expected" do
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git remote add origin git@github.com:danger/danger.git`
          File.open("#{dir}/file", "w") { |file| file.write("1\n2\n3\n4\n5\n") }
          `git add .`
          `git commit --no-gpg-sign -m "ok"`

          `git checkout -b new --quiet`
          File.open("#{dir}/file", "w") { |file| file.write("1\n2\n3\n5\n") }
          `git add .`
          `git commit --no-gpg-sign -m "another"`

          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

          expect(@dm.git.deletions).to eq(1)
        end
      end
    end

    describe "#commits" do
      it "returns the commits" do
        with_git_repo do |dir|
          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "new")

          messages = @dm.git.commits.map(&:message)
          expect(messages).to eq(["another"])
        end
      end
    end
  end

  describe "#renamed_files" do
    it "returns array of hashes with names before and after" do
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git remote add origin git@github.com:danger/danger.git`

          Dir.mkdir(File.join(dir, "first"))
          Dir.mkdir(File.join(dir, "second"))

          File.open(File.join(dir, "first", "a"), "w") { |f| f.write("hi") }
          File.open(File.join(dir, "second", "b"), "w") { |f| f.write("bye") }
          File.open(File.join(dir, "c"), "w") { |f| f.write("Hello") }

          `git add .`
          `git commit --no-gpg-sign -m "Add files"`
          `git checkout -b rename_files --quiet`

          File.delete(File.join(dir, "first", "a"))
          File.delete(File.join(dir, "second", "b"))
          File.delete(File.join(dir, "c"))

          File.open(File.join(dir, "a"), "w") { |f| f.write("hi") }
          File.open(File.join(dir, "first", "b"), "w") { |f| f.write("bye") }
          File.open(File.join(dir, "second", "c"), "w") { |f| f.write("Hello") }

          # Use -A here cause for older versions of git
          # add . don't add removed files to index
          `git add -A .`
          `git commit --no-gpg-sign -m "Rename files"`

          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "rename_files")

          expectation = [
            { before: "first/a", after: "a" },
            { before: "second/b", after: "first/b" },
            { before: "c", after: "second/c" }
          ]

          expect(@dm.git.renamed_files).to eq(expectation)
        end
      end
    end

    it "returns readable names for files with non-ASCII characters and spaces" do
      Dir.mktmpdir do |dir|
        Dir.chdir dir do
          `git init -b master`
          `git remote add origin git@github.com:danger/danger.git`

          File.write("文件.md", "hi")
          File.write("a b.md", "bye")
          `git add .`
          `git commit --no-gpg-sign -m "Add files"`
          `git checkout -b rename_files --quiet`

          File.rename("文件.md", "résumé.md")
          File.rename("a b.md", "c d.md")
          `git add -A .`
          `git commit --no-gpg-sign -m "Rename files"`

          @dm = testing_dangerfile
          @dm.env.scm.diff_for_folder(dir, from: "master", to: "rename_files")

          expect(@dm.git.renamed_files).to contain_exactly(
            { before: "文件.md", after: "résumé.md" },
            { before: "a b.md", after: "c d.md" }
          )
        end
      end
    end

    [true, false].each do |quote_path|
      it "returns readable names for files with quotes when core.quotePath is #{quote_path}" do
        skip "Windows does not allow quotes in file names" if Gem.win_platform?

        Dir.mktmpdir do |dir|
          Dir.chdir dir do
            `git init -b master`
            `git remote add origin git@github.com:danger/danger.git`
            `git config core.quotePath #{quote_path}`

            File.write("a \"b\".md", "hi")
            File.write("文 \"b\".md", "bye")
            `git add .`
            `git commit --no-gpg-sign -m "Add files"`
            `git checkout -b rename_files --quiet`

            File.rename("a \"b\".md", "c d.md")
            File.rename("文 \"b\".md", "é \"d\".md")
            `git add -A .`
            `git commit --no-gpg-sign -m "Rename files"`

            @dm = testing_dangerfile
            @dm.env.scm.diff_for_folder(dir, from: "master", to: "rename_files")

            expect(@dm.git.renamed_files).to contain_exactly(
              { before: "a \"b\".md", after: "c d.md" },
              { before: "文 \"b\".md", after: "é \"d\".md" }
            )
          end
        end
      end
    end
  end

  describe "#ensure_commitish_exists_on_branch!" do
    def git(dir, command)
      require "open3"
      output, status = Open3.capture2e("git", "-C", dir, *command.split(" "))
      raise "git #{command} failed: #{output}" unless status.success?

      output.strip
    end

    def commit(dir, message)
      File.write(File.join(dir, "file"), message)
      git(dir, "add file")
      git(dir, "-c user.name=Danger -c user.email=danger@example.com commit --no-gpg-sign -q -m #{message}")
      git(dir, "rev-parse HEAD")
    end

    # An origin with a feature branch of 30 commits, cloned with the given options, then one more commit on origin.
    def with_cloned_repo(clone_options)
      Dir.mktmpdir do |tmp|
        origin = File.join(tmp, "origin")
        clone = File.join(tmp, "clone")
        Dir.mkdir(origin)
        git(origin, "init -q -b feature")
        30.times { |i| commit(origin, "commit-#{i}") }
        git(tmp, "clone -q #{clone_options} file://#{origin} #{clone}".squeeze(" "))
        new_commit = commit(origin, "new")

        repo = described_class.new
        repo.folder = clone
        yield repo, clone, new_commit
      end
    end

    it "keeps a full clone complete" do
      with_cloned_repo("") do |repo, clone, new_commit|
        repo.ensure_commitish_exists_on_branch!("feature", new_commit)

        expect(git(clone, "cat-file -t #{new_commit}")).to eq("commit")
        expect(git(clone, "rev-parse --is-shallow-repository")).to eq("false")
        expect(git(clone, "rev-list --count #{new_commit}")).to eq("31")
      end
    end

    it "fetches a commit that is only in a pull request ref" do
      with_cloned_repo("") do |repo, clone, new_commit|
        origin = File.join(File.dirname(clone), "origin")
        git(origin, "update-ref refs/pull/1/head #{new_commit}")
        git(origin, "reset -q --hard HEAD~1")

        repo.ensure_commitish_exists_on_branch!("refs/pull/1/head", new_commit)

        expect(git(clone, "rev-parse refs/remotes/origin/pull/1/head")).to eq(new_commit)
      end
    end

    it "deepens a shallow clone" do
      with_cloned_repo("--depth 1") do |repo, clone, new_commit|
        repo.ensure_commitish_exists_on_branch!("feature", new_commit)

        expect(git(clone, "cat-file -t #{new_commit}")).to eq("commit")
        expect(git(clone, "rev-parse --is-shallow-repository")).to eq("true")
        expect(git(clone, "rev-list --count #{new_commit}")).to eq("20")
      end
    end
  end
end
