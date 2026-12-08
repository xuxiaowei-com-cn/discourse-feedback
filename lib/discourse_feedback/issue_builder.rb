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

    # 后台配置的勾选项：
    #   key:en=English;zh_CN=中文;tag=CNB标签
    # 多项用 | 分隔；tag 留空时用中文标签作为 CNB 标签名。
    def flags(locale: nil)
      requested = normalize_locale(locale).presence || "en"
      Array(SiteSetting.feedback_flags)
        .flat_map { |item| item.to_s.split(/[\n|]/) }
        .filter_map do |raw|
          key, rest = raw.to_s.split(":", 2)
          key = key.to_s.strip
          rest = rest.to_s.strip
          next if key.blank? || rest.blank?

          translations = {}
          tag = ""
          next if !rest.include?("=")

          rest.split(";").each do |pair|
            name, value = pair.split("=", 2)
            name = name.to_s.strip.downcase
            value = value.to_s.strip
            next if name.blank? || value.blank?

            if name == "tag"
              tag = value
            else
              translations[name] = value
            end
          end

          language = requested.split("_").first
          language_match =
            translations.find { |name, _| name.start_with?("#{language}_") }&.last
          label =
            translations[requested] || translations[language] || language_match ||
              translations["en"] || translations["zh_cn"] || translations.values.first
          next if label.blank?

          tag = translations["zh_cn"] if tag.blank?
          { key: key, label: label, tag: tag.presence || label }
        end
        .uniq { |flag| flag[:key] }
    end

    def normalize_locale(value)
      value.to_s.tr("-", "_").downcase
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
             app_locale:, flags:, selected_keys:, host:)
      quoted = content.to_s.lines.map { |line| "> #{line.chomp}" }.join("\n")
      flag_lines =
        flags
          .map do |flag|
            "- #{flag[:tag]}：#{selected_keys.include?(flag[:key]) ? "是" : "否"}"
          end
          .join("\n")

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
        #{flag_lines}

        ### 反馈内容

        #{quoted}
      MARKDOWN
    end
  end
end
