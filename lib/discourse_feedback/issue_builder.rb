# frozen_string_literal: true

module ::DiscourseFeedback
  # Formats the private CNB issue. The body is a small audit header followed by
  # the user's text; the text is quoted so headings inside it cannot reshape
  # the issue layout.
  module IssueBuilder
    module_function

    DEFAULT_TIME_ZONE = "Asia/Shanghai".freeze

    # CNB 仓库里预定义的平台标签；名称必须与标签本身完全一致。
    PLATFORM_LABELS = %w[iOS Android Harmony].freeze

    # 反馈类型与内容标签；仓库里需要预先创建同名标签。
    BUG_LABEL = "缺陷问题"
    FEATURE_LABEL = "功能建议"
    CHILD_SAFETY_LABEL = "涉及儿童"
    SEXUAL_CONTENT_LABEL = "涉及色情"
    POLITICAL_LABEL = "涉及政治"
    OTHER_LABEL = "其他"

    # 反馈时间使用的时区：插件设置里的 IANA 名称，默认中国时区。
    def time_zone
      name = SiteSetting.feedback_timezone.to_s.strip
      zone =
        begin
          ActiveSupport::TimeZone[name]
        rescue StandardError
          nil
        end
      zone || ActiveSupport::TimeZone[DEFAULT_TIME_ZONE] || Time.zone ||
        ActiveSupport::TimeZone["UTC"]
    end

    def now
      Time.now.in_time_zone(time_zone)
    end

    def platform_label(platform)
      value = platform.to_s.strip
      PLATFORM_LABELS.include?(value) ? value : nil
    end

    def title(content)
      first_line = content.to_s.lines.map(&:strip).reject(&:empty?).first.to_s
      summary = first_line.gsub(/\s+/, " ").truncate(40, omission: "…")
      summary = now.strftime("%Y-%m-%d %H:%M") if summary.blank?
      "【App 反馈】#{summary}".truncate(250, omission: "…")
    end

    def body(content:, contact:, user:, app_version:, app_platform:, app_id:, app_install_channel:,
             app_locale:, involves_child:, involves_sexual_content:, involves_politics:,
             involves_other:, is_bug:, is_feature:, host:)
      quoted = content.to_s.lines.map { |line| "> #{line.chomp}" }.join("\n")

      <<~MARKDOWN
        ### 应用内反馈

        - 时间：#{now.strftime("%Y-%m-%d %H:%M:%S %z")}
        - 论坛：#{host}
        - 用户：#{user.present? ? "@#{user.username}" : "匿名"}
        - 联系方式：#{contact.presence || "未填写"}
        - 版本：#{app_version.presence || "未知"}
        - 平台：#{app_platform.presence || "未知"}
        - 应用标识：#{app_id.presence || "未知"}
        - 安装渠道：#{app_install_channel.presence || "未记录"}
        - 语言：#{app_locale.presence || "未知"}
        - 缺陷问题：#{is_bug ? "是" : "否"}
        - 功能建议：#{is_feature ? "是" : "否"}
        - 涉及儿童：#{involves_child ? "是" : "否"}
        - 涉及色情：#{involves_sexual_content ? "是" : "否"}
        - 涉及政治：#{involves_politics ? "是" : "否"}
        - 其他：#{involves_other ? "是" : "否"}

        ### 反馈内容

        #{quoted}
      MARKDOWN
    end
  end
end
