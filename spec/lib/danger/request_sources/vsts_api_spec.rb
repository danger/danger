# frozen_string_literal: true

require "danger/request_sources/vsts_api"

RSpec.describe Danger::RequestSources::VSTSAPI, host: :vsts do
  describe "#inspect" do
    it "masks personal access token on inspect" do
      allow(ENV).to receive(:[]).with("ENVDANGER_VSTS_API_TOKEN") { "supertopsecret" }
      api = described_class.new("danger", 1, stub_env)

      inspected = api.inspect

      expect(inspected).to include(%(@token="********"))
    end

    it "handles http hosts" do
      env = stub_env
      env["DANGER_VSTS_HOST"] = "http://my_url"
      api = described_class.new("danger", 1, env)
      expect(api.pr_api_endpoint).to eq("http://my_url/_apis/git/repositories/danger/pullRequests/1")
      env["DANGER_VSTS_HOST"] = "my_url"
      api = described_class.new("danger", 1, env)
      expect(api.pr_api_endpoint).to eq("https://my_url/_apis/git/repositories/danger/pullRequests/1")
    end

    it "checks uses ssl only for https urls" do
      env = stub_env
      env["DANGER_VSTS_HOST"] = "http://my_url"
      api = described_class.new("danger", 1, env)
      expect(api.send(:use_ssl)).to eq(false)

      env["DANGER_VSTS_HOST"] = "https://my_url"
      api = described_class.new("danger", 1, env)
      expect(api.send(:use_ssl)).to eq(true)
    end
  end

  describe "#fetch_pr_json" do
    it "raises an error with the HTTP status when Azure DevOps returns an error" do
      stub_request(:get, "https://example.visualstudio.com/example/_apis/git/repositories/danger/pullRequests/1?api-version=3.0").
        to_return(status: 404, body: '{"message":"Not found."}')
      api = described_class.new("danger", 1, stub_env)
      expect { api.fetch_pr_json }.to raise_error(RuntimeError, %r{Error fetching .*pullRequests/1\?api-version=3.0: 404 .*Not found})
    end
  end

  describe "#update_comment" do
    let(:url) { "https://example.visualstudio.com/example/_apis/git/repositories/danger/pullRequests/1/threads/7/comments/8?api-version=3.0" }
    let(:api) { described_class.new("danger", 1, stub_env) }

    it "updates the comment without printing the request" do
      stub_request(:patch, url).to_return(status: 200, body: "{}")
      expect { api.update_comment(7, 8, "Hello") }.not_to output.to_stdout
      expect(a_request(:patch, url).with(body: { content: "Hello" }.to_json)).to have_been_made
    end

    it "raises an error with the URL, HTTP status and body when Azure DevOps returns an error" do
      stub_request(:patch, url).to_return(status: 403, body: '{"message":"Forbidden."}')
      expect { api.update_comment(7, 8, "Hello") }.to \
        raise_error(RuntimeError, %r{Error updating .*threads/7/comments/8\?api-version=3\.0 on Azure DevOps: 403 .*Forbidden})
    end
  end

  describe "posting comments" do
    let(:url) { "https://example.visualstudio.com/example/_apis/git/repositories/danger/pullRequests/1/threads?api-version=3.0" }
    let(:api) { described_class.new("danger", 1, stub_env) }

    it "posts a comment" do
      stub_request(:post, url).to_return(status: 200, body: "{}")
      api.post_comment("Hello")
      expect(a_request(:post, url)).to have_been_made
    end

    it "raises an error with the URL, HTTP status and body when Azure DevOps rejects a comment" do
      stub_request(:post, url).to_return(status: 403, body: '{"message":"Forbidden."}')
      expect { api.post_comment("Hello") }.to \
        raise_error(RuntimeError, %r{Error posting to .*pullRequests/1/threads\?api-version=3\.0 on Azure DevOps: 403 .*Forbidden})
    end

    it "raises an error when Azure DevOps rejects an inline comment" do
      stub_request(:post, url).to_return(status: 400, body: '{"message":"Bad line."}')
      expect { api.post_inline_comment("Hello", "/a.rb", 1) }.to raise_error(RuntimeError, /on Azure DevOps: 400 .*Bad line/)
    end
  end
end
