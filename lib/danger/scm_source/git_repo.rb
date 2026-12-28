# frozen_string_literal: true

# For more info see: https://github.com/schacon/ruby-git

require "git"

module Danger
  class GitRepo
    attr_accessor :diff, :log, :folder

    def diff_for_folder(folder, from: "master", to: "HEAD", lookup_top_level: false)
      self.folder = folder
      git_top_level = find_git_top_level_if_needed!(folder, lookup_top_level)

      repo = Git.open(git_top_level)

      ensure_commitish_exists!(from)
      ensure_commitish_exists!(to)

      merge_base = find_merge_base(repo, from, to)
      commits_in_branch_count = commits_in_branch_count(from, to)

      self.diff = repo.diff(merge_base, to)
      self.log = repo.log(commits_in_branch_count).between(from, to)
    end

    def renamed_files
      # Get raw diff with --find-renames --diff-filter
      # We need to pass --find-renames cause
      # older versions of git don't use this flag as default
      # Without core.quotePath, git leaves non-ASCII characters as they are in
      # quoted paths, and Git::EscapedPath only handles escaped ones
      diff = exec(
        "-c core.quotePath=true diff #{self.diff.from} #{self.diff.to} --find-renames --diff-filter=R"
      ).lines.map { |line| line.tr("\n", "") }

      before_name_regexp = /^rename from (.*)$/
      after_name_regexp = /^rename to (.*)$/

      # Extract old and new paths via regexp
      diff.each_with_index.map do |line, index|
        before_match = line.match(before_name_regexp)
        next unless before_match

        after_match = diff.fetch(index + 1, "").match(after_name_regexp)
        next unless after_match

        {
          before: unescape_path(before_match.captures.first),
          after: unescape_path(after_match.captures.first)
        }
      end.compact
    end

    def exec(string)
      require "open3"
      Dir.chdir(self.folder || ".") do
        git_command = string.split(" ").dup.unshift("git")
        Open3.popen2(default_env, *git_command) do |_stdin, stdout, _wait_thr|
          stdout.set_encoding(Encoding::UTF_8).read.scrub.rstrip
        end
      end
    end

    def head_commit
      exec("rev-parse HEAD")
    end

    def tags
      exec("tag")
    end

    def origins
      exec("remote show origin -n").lines.grep(/Fetch URL/)[0].split(": ", 2)[1].chomp
    end

    def ensure_commitish_exists!(commitish)
      return ensure_commitish_exists_on_branch!(commitish, commitish) if commit_is_ref?(commitish)
      return if commit_exists?(commitish)

      git_in_depth_fetch
      raise_if_we_cannot_find_the_commit(commitish) if commit_not_exists?(commitish)
    end

    def ensure_commitish_exists_on_branch!(branch, commitish)
      return if commit_exists?(commitish)

      success =
        incremental_fetch_depths.any? do |depth|
          git_fetch_branch_to_depth(branch, depth)
          commit_exists?(commitish)
        end

      return if success

      git_in_depth_fetch
      raise_if_we_cannot_find_the_commit(commitish) if commit_not_exists?(commitish)
    end

    private

    # Git quotes paths with non-ASCII characters or quotes, for example "\346\226\207.md"
    def unescape_path(path)
      return path unless path.start_with?('"')

      Git::EscapedPath.new(path[1..-2]).unescape
    end

    # Fetching with --depth makes a full clone shallow, so only shallow repositories are deepened.
    def shallow?
      exec("rev-parse --is-shallow-repository") == "true"
    end

    # The depths to deepen a shallow repository to, one at a time, or a single fetch without a depth.
    def incremental_fetch_depths
      return [nil] unless shallow?

      depth = 0
      (3..6).map { |factor| depth += Math.exp(factor).to_i }
    end

    def git_in_depth_fetch
      shallow? ? exec("fetch --depth 1000000") : exec("fetch")
    end

    # @param [String] branch a branch name, or a full ref such as `refs/pull/1/head`
    def git_fetch_branch_to_depth(branch, depth)
      depth_option = depth ? "--depth=#{depth} " : ""
      ref = branch.start_with?("refs/") ? branch : "refs/heads/#{branch}"
      exec("fetch #{depth_option}--prune origin +#{ref}:#{ref.sub(%r{\Arefs/(heads/)?}, 'refs/remotes/origin/')}")
    end

    def default_env
      # Danger parses git's output, so it must be in English. LC_ALL and LANGUAGE override LANG.
      { "LANG" => "en_US.UTF-8", "LC_ALL" => "en_US.UTF-8", "LANGUAGE" => "en_US:en" }
    end

    def raise_if_we_cannot_find_the_commit(commitish)
      raise "Commit #{commitish[0..7]} doesn't exist. Are you running `danger local/pr` against the correct repository? Also this usually happens when you rebase/reset and force-pushed."
    end

    def commit_exists?(sha1)
      !commit_not_exists?(sha1)
    end

    def commit_not_exists?(sha1)
      exec("rev-parse --quiet --verify #{sha1}^{commit}").empty?
    end

    def find_merge_base(repo, from, to)
      possible_merge_base = possible_merge_base(repo, from, to)
      return possible_merge_base if possible_merge_base

      possible_merge_base = find_merge_base_with_incremental_fetch(repo, from, to)
      return possible_merge_base if possible_merge_base

      git_in_depth_fetch
      possible_merge_base = possible_merge_base(repo, from, to)

      raise "Cannot find a merge base between #{from} and #{to}. If you are using shallow clone/fetch, try increasing the --depth" unless possible_merge_base

      possible_merge_base
    end

    def find_merge_base_with_incremental_fetch(repo, from, to)
      from_is_ref = commit_is_ref?(from)
      to_is_ref = commit_is_ref?(to)

      return unless from_is_ref || to_is_ref

      incremental_fetch_depths.each do |depth|
        git_fetch_branch_to_depth(from, depth) if from_is_ref
        git_fetch_branch_to_depth(to, depth) if to_is_ref
        merge_base = possible_merge_base(repo, from, to)
        return merge_base if merge_base
      end

      nil
    end

    def possible_merge_base(repo, from, to)
      [repo.merge_base(from, to)].find { |base| commit_exists?(base) }
    end

    def commits_in_branch_count(from, to)
      exec("rev-list #{from}..#{to} --count").to_i
    end

    def commit_is_ref?(commit)
      /[a-f0-9]{5,40}/ !~ commit
    end

    def find_git_top_level_if_needed!(folder, lookup_top_level)
      git_top_level = Dir.chdir(folder) { exec("rev-parse --show-toplevel") }
      return git_top_level if lookup_top_level

      # To keep backward compatibility, `GitRepo#diff_for_folder` expects folder
      # to be top level git directory or requires `true` to `lookup_top_level`.
      # https://github.com/danger/danger/pull/1178
      return folder if compare_path(git_top_level, folder)

      message = "#{folder} is not the top level git directory. Pass correct path or `true` to `lookup_top_level` option for `diff_for_folder`"
      raise ArgumentError, message
    end

    # Compare given paths as realpath. Return true if both are same.
    # `git rev-parse --show-toplevel` returns a path resolving symlink. In rspec, given path can
    # be a temporary directory's path created under a symlinked directory `/var`.
    def compare_path(path1, path2)
      Pathname.new(path1).realdirpath == Pathname.new(path2).realdirpath
    end
  end
end

module Danger
  class GitRepo
    module MergeBase
      # Use git-merge-base https://git-scm.com/docs/git-merge-base to
      # find as good common ancestors as possible for a merge
      def merge_base(commit1, commit2, *other_commits)
        Open3.popen2("git", "merge-base", commit1, commit2, *other_commits) { |_stdin, stdout, _wait_thr| stdout.read.rstrip }
      end
    end
  end
end

# Git::Base became a compatibility module included in Git::Repository in git 5.0.
# Prepend Danger's extension to the concrete repository class in either version.
if defined?(Git::Base) && Git::Base.kind_of?(Class)
  Git::Base.prepend(Danger::GitRepo::MergeBase)
else
  Git::Repository.prepend(Danger::GitRepo::MergeBase)
end
