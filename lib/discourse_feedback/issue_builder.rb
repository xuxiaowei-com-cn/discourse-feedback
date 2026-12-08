# frozen_string_literal: true

module ::DiscourseFeedback
  # Formats the private CNB issue. The body is a small audit header followed by
  # the user's text; the text is quoted so headings inside it cannot reshape
  # the issue layout.
  module IssueBuilder
    module_function

    # CNB 仓库里预定义的平台标签；名称必须与标签本身完全一致。
    PLATFORM_LABELS = %w[iOS Android Harmony].freeze

    def platform_label(platform)
      value = platform.to_s.strip
      PLATFORM_LABELS.include?(value) ? value : nil
    end

    def title(content)
      first_line = content.to_s.lines.map(&:strip).reject(&:empty?).first.to_s
      summary = first_line.gsub(/\s+/, " ").truncate(40, omission: "…")
      summary = Time.zone.now.strftime("%Y-%m-%d %H:%M") if summary.blank?
      "【App 反馈】#{summary}".truncate(250, omission: "…")
    end

    def body(content:, contact:, user:, app_version:, app_platform:, app_id:, app_locale:, host:)
      quoted = content.to_s.lines.map { |line| "> #{line.chomp}" }.join("\n")

      <<~MARKDOWN
        ### 应用内反馈

        - 时间：#{Time.zone.now.strftime("%Y-%m-%d %H:%M:%S %Z")}
        - 论坛：#{host}
        - 用户：#{user.present? ? "@#{user.username}" : "匿名"}
        - 联系方式：#{contact.presence || "未填写"}
        - 版本：#{app_version.presence || "未知"}
        - 平台：#{app_platform.presence || "未知"}
        - 应用标识：#{app_id.presence || "未知"}
        - 语言：#{app_locale.presence || "未知"}

        ### 反馈内容

        #{quoted}
      MARKDOWN
    end
  end
end
