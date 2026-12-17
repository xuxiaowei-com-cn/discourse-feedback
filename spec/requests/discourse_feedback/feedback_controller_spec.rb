# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseFeedback::FeedbackController do
  fab!(:user)

  let(:cnb_url) { "https://api.cnb.cool/xuxiaowei.io/discourse-app-release/-/issues" }
  let(:issue_url) { "https://cnb.cool/xuxiaowei.io/discourse-app-release/-/issues/3" }

  before do
    SiteSetting.feedback_enabled = true
    SiteSetting.feedback_require_captcha = true
    SiteSetting.feedback_platform = "cnb"
    SiteSetting.feedback_cnb_repo = "xuxiaowei.io/discourse-app-release"
    SiteSetting.feedback_cnb_token = "token"
    SiteSetting.feedback_receipt_secret = "receipt-secret"
    SiteSetting.feedback_notify_enabled = false
    SiteSetting.feedback_flags =
      "bug:zh_CN=缺陷问题;en=Bug report;tag=缺陷问题|" \
        "feature:zh_CN=功能建议;en=Feature suggestion;tag=功能建议|" \
        "child:zh_CN=涉及儿童;en=Involves children;tag=涉及儿童|" \
        "sexual:zh_CN=涉及色情;en=Involves sexual content;tag=涉及色情|" \
        "political:zh_CN=涉及政治;en=Involves political content;tag=涉及政治|" \
        "other:zh_CN=其他;en=Other;tag=其他"
    SiteSetting.feedback_ip_rate_limit = 100
    SiteSetting.feedback_user_rate_limit = 100

    allow(DiscourseFeedback::Captcha).to receive(:configured?).and_return(true)
    allow(DiscourseFeedback::Captcha).to receive(:provider).and_return("hcaptcha")
    allow(DiscourseFeedback::Captcha).to receive(:site_key).and_return("site-key")
    allow(DiscourseFeedback::Captcha).to receive(:verify!).and_return(true)
    allow(DiscourseFeedback::CnbClient).to receive(:create_issue).and_return(
      { number: "3", url: issue_url },
    )
    allow(DiscourseFeedback::CnbClient).to receive(:add_labels).and_return(true)
  end

  def submit(overrides = {})
    post "/feedback",
         params: {
           feedback_content: "儿童安全：请检查这个论坛",
           feedback_contact: "a@example.com",
           captcha_token: "captcha-token",
           app_version: "v0.0.15-2-gd4b7e71",
           app_platform: "Harmony",
           app_id: "io.xuxiaowei.www",
           app_install_channel: "com.android.vending（source=2）",
           app_locale: "zh_CN",
           feedback_flags: "bug,feature,child,sexual,political,other",
         }.merge(overrides),
         headers: {
           "ACCEPT" => "application/json",
         }
  end

  describe "#public_config" do
    it "returns the public captcha and length settings" do
      get "/feedback/config"

      expect(response.status).to eq(200)
      expect(response.parsed_body).to include(
        "enabled" => true,
        "require_captcha" => true,
        "captcha_available" => true,
        "captcha_provider" => "hcaptcha",
        "captcha_site_key" => "site-key",
        "captcha_path" => "/feedback/captcha",
        "min_length" => 5,
        "max_length" => 2000,
        "contact_max_length" => 120,
        "flags" => [
          { "key" => "bug", "label" => "Bug report" },
          { "key" => "feature", "label" => "Feature suggestion" },
          { "key" => "child", "label" => "Involves children" },
          { "key" => "sexual", "label" => "Involves sexual content" },
          { "key" => "political", "label" => "Involves political content" },
          { "key" => "other", "label" => "Other" },
        ],
      )
    end

    it "returns flags in the requested language" do
      get "/feedback/config", params: { locale: "zh-Hans" }

      expect(response.status).to eq(200)
      expect(response.parsed_body["flags"].first).to eq(
        { "key" => "bug", "label" => "缺陷问题" },
      )
    end

    it "reports that captcha is unavailable when the plugin is not configured" do
      allow(DiscourseFeedback::Captcha).to receive(:configured?).and_return(false)

      get "/feedback/config"

      expect(response.status).to eq(200)
      expect(response.parsed_body["captcha_available"]).to eq(false)
      expect(response.parsed_body["captcha_provider"]).to be_nil
      expect(response.parsed_body["captcha_site_key"]).to be_nil
    end
  end

  describe "#create" do
    it "verifies captcha and creates a private issue" do
      submit

      expect(response.status).to eq(200)
      expect(response.parsed_body).to include("success" => true, "issue_number" => "3")
      expect(response.parsed_body["receipt"]).to be_present
      expect(DiscourseFeedback::Captcha).to have_received(:verify!) do |captcha_token, remote_ip:|
        expect(captcha_token).to eq("captcha-token")
        expect(remote_ip).to be_present
      end
      expect(DiscourseFeedback::CnbClient).to have_received(:create_issue).with(
        hash_including(
          title: "【App 反馈】儿童安全：请检查这个论坛",
          invisible: true,
          labels: ["Harmony"],
        ),
      )
      expect(DiscourseFeedback::CnbClient).to have_received(:add_labels).with(
        "3",
        ["缺陷问题", "功能建议", "涉及儿童", "涉及色情", "涉及政治", "其他"],
      )
    end

    it "includes the signed-in username but not for anonymous submissions" do
      sign_in(user)
      submit

      expect(DiscourseFeedback::CnbClient).to have_received(:create_issue) do |args|
        expect(args[:body]).to include("- 用户：@#{user.username}")
        expect(args[:body]).to include("- 联系方式：a@example.com")
        expect(args[:body]).to include("- 版本：v0.0.15-2-gd4b7e71")
        expect(args[:body]).to include("- 平台：Harmony")
        expect(args[:body]).to include("- 应用标识：io.xuxiaowei.www")
        expect(args[:body]).to include("- 安装渠道：com.android.vending（source=2）")
        expect(args[:body]).to include("- 涉及儿童：是")
        expect(args[:body]).to include("- 涉及色情：是")
        expect(args[:body]).to include("- 涉及政治：是")
        expect(args[:body]).to include("- 缺陷问题：是")
        expect(args[:body]).to include("- 功能建议：是")
        expect(args[:body]).to include("- 其他：是")
      end
    end

    it "rejects short content" do
      submit(feedback_content: "短")

      expect(response.status).to eq(422)
      expect(response.parsed_body["error"]).to eq("feedback.content_too_short")
      expect(DiscourseFeedback::CnbClient).not_to have_received(:create_issue)
    end

    it "rejects a contact that is too long" do
      submit(feedback_contact: "a" * 121)

      expect(response.status).to eq(422)
      expect(response.parsed_body["error"]).to eq("feedback.contact_too_long")
    end

    it "maps a failed captcha" do
      allow(DiscourseFeedback::Captcha).to receive(:verify!).and_raise(
        DiscourseFeedback::Captcha::VerificationFailed,
      )

      submit

      expect(response.status).to eq(422)
      expect(response.parsed_body["error"]).to eq("feedback.captcha_failed")
    end

    it "maps an unauthorized CNB token" do
      allow(DiscourseFeedback::CnbClient).to receive(:create_issue).and_raise(
        DiscourseFeedback::CnbClient::Unauthorized,
      )

      submit

      expect(response.status).to eq(502)
      expect(response.parsed_body["error"]).to eq("feedback.delivery_unauthorized")
    end

    it "refuses submissions when the plugin is disabled" do
      SiteSetting.feedback_enabled = false

      submit

      expect(response.status).to eq(503)
      expect(response.parsed_body["error"]).to eq("feedback.disabled")
    end
  end

  describe "#issue_status" do
    let(:receipt) do
      OpenSSL::HMAC.hexdigest(
        "SHA256",
        SiteSetting.feedback_receipt_secret,
        "discourse-feedback:3",
      )[0, 32]
    end

    before do
      allow(DiscourseFeedback::CnbClient).to receive(:issue_status).and_return(
        {
          number: "3",
          state: "open",
          state_reason: "open",
          created_at: "2026-12-08T11:45:48Z",
          updated_at: "2026-12-08T12:00:00Z",
          closed_at: "",
          labels: [{ name: "修复中", color: "#FB8C00", description: "" }],
        },
      )
    end

    it "returns status and labels for a valid receipt" do
      get "/feedback/issues/3", params: { receipt: receipt }

      expect(response.status).to eq(200)
      expect(response.parsed_body["issue"]["state"]).to eq("open")
      expect(response.parsed_body["issue"]["labels"].first).to include(
        "name" => "修复中",
        "color" => "#FB8C00",
      )
      expect(DiscourseFeedback::CnbClient).to have_received(:issue_status).with("3")
    end

    it "hides issues without a valid receipt" do
      get "/feedback/issues/3", params: { receipt: "wrong" }

      expect(response.status).to eq(404)
      expect(response.parsed_body["error"]).to eq("feedback.status_not_found")
      expect(DiscourseFeedback::CnbClient).not_to have_received(:issue_status)
    end
  end
end
