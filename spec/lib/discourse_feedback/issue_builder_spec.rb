# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseFeedback::IssueBuilder do
  fab!(:user)

  before { SiteSetting.feedback_timezone = "Asia/Shanghai" }

  describe ".flags" do
    it "returns localized labels and a stable CNB tag" do
      SiteSetting.feedback_flags = "bug:zh_CN=缺陷问题;en=Bug report;tag=缺陷问题"

      expect(described_class.flags(locale: "en-US")).to eq(
        [{ key: "bug", label: "Bug report", tag: "缺陷问题" }],
      )
      expect(described_class.flags(locale: "zh-Hans")).to eq(
        [{ key: "bug", label: "缺陷问题", tag: "缺陷问题" }],
      )
    end
  end

  describe ".title" do
    it "uses the first non-empty line as the summary" do
      expect(described_class.title("儿童安全：请检查论坛 A\n详情在第二行")).to eq(
        "【App 反馈】儿童安全：请检查论坛 A",
      )
    end

    it "falls back to the time when the content is empty" do
      expect(described_class.title("\n  \n")).to start_with("【App 反馈】")
    end
  end

  describe ".body" do
    it "includes the contact, user and a quoted body" do
      body =
        described_class.body(
          content: "第一行\n第二行",
          contact: "a@example.com",
          user: user,
          app_version: "v0.0.15-2-gd4b7e71",
          app_platform: "Harmony",
          app_id: "io.xuxiaowei.www",
          app_install_channel: "com.android.vending（source=2）",
          app_locale: "zh_CN",
          flags: [
            { key: "bug", label: "缺陷问题", tag: "缺陷问题" },
            { key: "feature", label: "功能建议", tag: "功能建议" },
            { key: "child", label: "涉及儿童", tag: "涉及儿童" },
            { key: "sexual", label: "涉及色情", tag: "涉及色情" },
            { key: "political", label: "涉及政治", tag: "涉及政治" },
            { key: "other", label: "其他", tag: "其他" },
          ],
          selected_keys: %w[bug feature child sexual political other],
          host: "https://www.xuxiaowei.com.cn",
        )

      expect(body).to include("- 用户：@#{user.username}")
      expect(body).to include("- 联系方式：a@example.com")
      expect(body).to include("- 版本：v0.0.15-2-gd4b7e71")
      expect(body).to include("- 平台：Harmony")
      expect(body).to include("- 应用标识：io.xuxiaowei.www")
      expect(body).to include("- 安装渠道：com.android.vending（source=2）")
      expect(body).to include("- 涉及儿童：是")
      expect(body).to include("- 涉及色情：是")
      expect(body).to include("- 涉及政治：是")
      expect(body).to include("- 缺陷问题：是")
      expect(body).to include("- 功能建议：是")
      expect(body).to include("- 其他：是")
      expect(body).to match(/\+0800/)
      expect(body).to include("> 第一行")
      expect(body).to include("> 第二行")
    end

    it "writes 未填写 when the contact is blank" do
      body =
        described_class.body(
          content: "内容",
          contact: "",
          user: nil,
          app_version: "",
          app_platform: "",
          app_id: "",
          app_install_channel: "",
          app_locale: "",
          flags: [{ key: "bug", label: "缺陷问题", tag: "缺陷问题" }],
          selected_keys: [],
          host: "https://www.xuxiaowei.com.cn",
        )

      expect(body).to include("- 用户：匿名")
      expect(body).to include("- 联系方式：未填写")
    end
  end
end
