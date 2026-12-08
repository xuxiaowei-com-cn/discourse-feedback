# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseFeedback::CnbClient do
  let(:repo) { "xuxiaowei.io/discourse-app-release" }
  let(:api_url) { "https://api.cnb.cool/#{repo}/-/issues" }

  before do
    SiteSetting.feedback_platform = "cnb"
    SiteSetting.feedback_cnb_repo = repo
    SiteSetting.feedback_cnb_token = "secret-token"
    SiteSetting.feedback_cnb_api_url = "https://api.cnb.cool"
    SiteSetting.feedback_cnb_web_url = "https://cnb.cool"
  end

  it "creates a private issue and returns its number and URL" do
    stub_request(:post, api_url).to_return(
      status: 201,
      body: { number: "3" }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )

    result = described_class.create_issue(
      title: "标题",
      body: "正文",
      invisible: true,
      labels: ["Harmony"],
    )

    expect(result).to eq(
      number: "3",
      url: "https://cnb.cool/#{repo}/-/issues/3",
    )
    expect(
      a_request(:post, api_url).with(
        headers: {
          "Authorization" => "secret-token",
          "Accept" => "application/vnd.cnb.api+json",
        },
        body: { title: "标题", body: "正文", invisible: true, labels: ["Harmony"] }.to_json,
      ),
    ).to have_been_made.once
  end

  it "raises Unauthorized on 403" do
    stub_request(:post, api_url).to_return(status: 403, body: "{}")

    expect {
      described_class.create_issue(title: "标题", body: "正文")
    }.to raise_error(DiscourseFeedback::CnbClient::Unauthorized)
  end

  it "raises Unavailable on 5xx" do
    stub_request(:post, api_url).to_return(status: 500, body: "{}")

    expect {
      described_class.create_issue(title: "标题", body: "正文")
    }.to raise_error(DiscourseFeedback::CnbClient::Unavailable)
  end

  it "reads an issue status and keeps label names and colors" do
    stub_request(:get, api_url.sub(%r{/issues\z}, "/issues/3")).to_return(
      status: 200,
      body: {
        number: "3",
        state: "open",
        state_reason: "open",
        created_at: "2026-12-08T11:45:48Z",
        updated_at: "2026-12-08T12:00:00Z",
        closed_at: "",
        labels: [{ name: "修复中", color: "#FB8C00", description: "" }],
        title: "should not be returned",
        body: "should not be returned",
      }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )

    result = described_class.issue_status("3")

    expect(result).to include(number: "3", state: "open")
    expect(result[:labels]).to eq(
      [{ name: "修复中", color: "#FB8C00", description: "" }],
    )
    expect(result).not_to have_key(:title)
    expect(result).not_to have_key(:body)
  end

  it "adds labels to an existing issue" do
    labels_url = api_url.sub(%r{/issues\z}, "/issues/3/labels")
    stub_request(:post, labels_url).to_return(status: 201, body: "[]")

    expect(described_class.add_labels("3", ["涉及儿童"])).to eq(true)
    expect(
      a_request(:post, labels_url).with(
        body: { labels: ["涉及儿童"] }.to_json,
      ),
    ).to have_been_made.once
  end

  it "returns false when a label cannot be added" do
    stub_request(:post, api_url.sub(%r{/issues\z}, "/issues/3/labels")).to_return(
      status: 422,
      body: "{}",
    )

    expect(described_class.add_labels("3", ["涉及儿童"])).to eq(false)
  end

  it "raises NotFound for an unknown issue" do
    stub_request(:get, api_url.sub(%r{/issues\z}, "/issues/999")).to_return(status: 404)

    expect {
      described_class.issue_status("999")
    }.to raise_error(DiscourseFeedback::CnbClient::NotFound)
  end

  it "raises NotConfigured without a token" do
    SiteSetting.feedback_cnb_token = ""

    expect {
      described_class.create_issue(title: "标题", body: "正文")
    }.to raise_error(DiscourseFeedback::CnbClient::NotConfigured)
  end
end
