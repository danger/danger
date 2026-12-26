# frozen_string_literal: true

require "danger/request_sources/bitbucket_server_api"

RSpec.describe Danger::RequestSources::BitbucketServerAPI, host: :bitbucket_server do
  describe "#fetch_pr_json" do
    it "raises a clear error with the HTTP status and body when the request fails" do
      api = described_class.new("danger", "danger", 1, stub_env)
      stub_request(:get, "https://stash.example.com/rest/api/1.0/projects/danger/repos/danger/pull-requests/1").
        to_return(status: 401, body: '{"errors":[{"message":"Authentication failed"}]}')

      expect { api.fetch_pr_json }.to raise_error(
        RuntimeError, %r{Error fetching .*pull-requests/1 from Bitbucket Server: 401 .*Authentication failed}
      )
    end
  end

  describe "#inspect" do
    it "masks password on inspect" do
      allow(ENV).to receive(:[]).with("ENVDANGER_BITBUCKETSERVER_PASSWORD") { "supertopsecret" }
      api = described_class.new("danger", "danger", 1, stub_env)

      inspected = api.inspect

      expect(inspected).to include(%(@password="********"))
    end

    it "handles http hosts" do
      env = stub_env
      env["DANGER_BITBUCKETSERVER_HOST"] = "http://my_url"
      api = described_class.new("danger", "danger", 1, env)
      expect(api.pr_api_endpoint).to eq("http://my_url/rest/api/1.0/projects/danger/repos/danger/pull-requests/1")
      env["DANGER_BITBUCKETSERVER_HOST"] = "my_url"
      api = described_class.new("danger", "danger", 1, env)
      expect(api.pr_api_endpoint).to eq("https://my_url/rest/api/1.0/projects/danger/repos/danger/pull-requests/1")
    end

    it "checks uses ssl only for https urls" do
      env = stub_env
      env["DANGER_BITBUCKETSERVER_HOST"] = "http://my_url"
      api = described_class.new("danger", "danger", 1, env)
      expect(api.send(:use_ssl)).to eq(false)

      env["DANGER_BITBUCKETSERVER_HOST"] = "https://my_url"
      api = described_class.new("danger", "danger", 1, env)
      expect(api.send(:use_ssl)).to eq(true)
    end

    it "post build successful" do
      allow(ENV).to receive(:[]).with("ENVDANGER_BITBUCKETSERVER_PASSWORD") { "supertopsecret" }
      stub_request(:post, "https://stash.example.com/rest/build-status/1.0/commits/04dede05fb802bf1e6c69782ae98592d29c03b80").
        with(body: "{\"state\":\"SUCCESSFUL\",\"key\":\"danger\",\"url\":\"build_job_link\",\"description\":\"description\"}",
             headers: { "Accept" => "*/*", "Accept-Encoding" => "gzip;q=1.0,deflate;q=0.6,identity;q=0.3", "Authorization" => "Basic YS5uYW1lOmFfcGFzc3dvcmQ=", "Content-Type" => "application/json", "User-Agent" => "Ruby" }).
        to_return(status: 204, body: "", headers: {})
      api = described_class.new("danger", "danger", 1, stub_env)
      changesetId = "04dede05fb802bf1e6c69782ae98592d29c03b80"
      response = api.update_pr_build_status("SUCCESSFUL", changesetId, "build_job_link", "description")
      expect(response).to eq(nil)
    end
  end

  describe "#post_comment" do
    it "raises an error naming the URL and the HTTP status when Bitbucket Server returns an error" do
      stub_request(:post, "https://stash.example.com/rest/api/1.0/projects/danger/repos/danger/pull-requests/1/comments").
        to_return(status: 500, body: "Boom")
      api = described_class.new("danger", "danger", 1, stub_env)
      expect { api.post_comment("Hello") }.to raise_error(RuntimeError, %r{Error posting to .*pull-requests/1/comments on Bitbucket Server: 500 .*Boom})
    end
  end

  describe "#delete_comment" do
    it "raises an error with the HTTP status when Bitbucket Server returns an error" do
      stub_request(:delete, "https://stash.example.com/rest/api/1.0/projects/danger/repos/danger/pull-requests/1/comments/42?version=3").
        to_return(status: 403, body: '{"errors":[{"message":"Forbidden"}]}')
      api = described_class.new("danger", "danger", 1, stub_env)
      expect { api.delete_comment(42, 3) }.to raise_error(RuntimeError, /Error deleting comment on Bitbucket Server: 403 .*Forbidden/)
    end

    it "warns and does not raise when the comment has replies or was edited" do
      stub_request(:delete, "https://stash.example.com/rest/api/1.0/projects/danger/repos/danger/pull-requests/1/comments/42?version=3").
        to_return(status: 409, body: '{"errors":[{"message":"Comment was modified"}]}')
      api = described_class.new("danger", "danger", 1, stub_env)
      expect { api.delete_comment(42, 3) }.to output(/Could not delete an old Danger comment on Bitbucket Server: 409/).to_stderr
    end
  end

  describe "#delete_comment when the comment is already gone" do
    it "does not raise an error" do
      stub_request(:delete, "https://stash.example.com/rest/api/1.0/projects/danger/repos/danger/pull-requests/1/comments/42?version=3").
        to_return(status: 404, body: "")
      api = described_class.new("danger", "danger", 1, stub_env)
      expect { api.delete_comment(42, 3) }.not_to raise_error
    end
  end

  describe "ssl verification" do
    it "sets ssl verification environment variable to false" do
      stub_env = { "DANGER_BITBUCKETSERVER_HOST" => "https://my_url", "DANGER_BITBUCKETSERVER_VERIFY_SSL" => "false" }

      api = described_class.new("danger", "danger", 1, stub_env)
      expect(api.verify_ssl).to be_falsey
    end

    it "sets ssl verification environment variable to true" do
      stub_env = { "DANGER_BITBUCKETSERVER_HOST" => "https://my_url", "DANGER_BITBUCKETSERVERVERIFY_SSL" => "true" }

      api = described_class.new("danger", "danger", 1, stub_env)
      expect(api.verify_ssl).to be_truthy
    end

    it "sets ssl verification environment variable to wrong input" do
      stub_env = { "DANGER_BITBUCKETSERVER_HOST" => "https://my_url", "DANGER_BITBUCKETSERVER_VERIFY_SSL" => "wronginput" }

      api = described_class.new("danger", "danger", 1, stub_env)
      expect(api.verify_ssl).to be_truthy
    end

    it "unsets ssl verification environment variable" do
      stub_env = { "DANGER_BITBUCKETSERVER_HOST" => "https://my_url" }

      api = described_class.new("danger", "danger", 1, stub_env)
      expect(api.verify_ssl).to be_truthy
    end
  end
end
