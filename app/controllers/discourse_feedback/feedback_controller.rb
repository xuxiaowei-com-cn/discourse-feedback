# frozen_string_literal: true

require "openssl"

module ::DiscourseFeedback
  class FeedbackController < ::ApplicationController
    requires_plugin PLUGIN_NAME

    CONTACT_MAX_LENGTH = 120
    APP_VERSION_MAX_LENGTH = 80
    APP_PLATFORM_MAX_LENGTH = 20
    APP_ID_MAX_LENGTH = 120
    APP_INSTALL_CHANNEL_MAX_LENGTH = 200
    APP_LOCALE_MAX_LENGTH = 20

    # App 内提交没有浏览器会话，也就不存在 CSRF；仍然要求验证码、限流与长度校验。
    skip_before_action :verify_authenticity_token, only: :create
    skip_before_action :check_xhr, only: %i[public_config captcha create issue_status]

    # 不要把这个 action 命名为 config：它会覆盖 AbstractController::Base#config，
    # render 内部调用 config.logger 时会递归回本 action，导致 SystemStackError。
    def public_config
      captcha_configured = Captcha.configured?
      render json: {
               enabled: SiteSetting.feedback_enabled,
               require_captcha: SiteSetting.feedback_require_captcha,
               captcha_available:
                 !SiteSetting.feedback_require_captcha || captcha_configured,
               captcha_provider: captcha_configured ? Captcha.provider : nil,
               captcha_site_key: captcha_configured ? Captcha.site_key : nil,
               captcha_path: "/feedback/captcha",
               min_length: SiteSetting.feedback_min_length,
               max_length: SiteSetting.feedback_max_length,
               contact_max_length: CONTACT_MAX_LENGTH,
             }
    end

    # 验证码页必须从论坛域名加载：hCaptcha / reCAPTCHA 的 site key 只允许论坛域名，
    # 从 App 的 rawfile（file://）加载会被判「请求未获允许」。
    def captcha
      path = File.expand_path("../../../public/captcha.html", __dir__)
      return head :not_found if !File.file?(path)

      # 这个页面只服务验证码组件。自己设置 CSP，Rails 的 CSP 中间件看到已有
      # Content-Security-Policy 就会跳过覆盖；否则 Discourse 的 strict-dynamic
      # 策略会拦住页面里的内联初始化脚本。
      response.headers[
        "Content-Security-Policy"
      ] = "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' https:; " \
        "style-src 'unsafe-inline' https:; img-src https: data: blob:; " \
        "frame-src https: blob: data:; connect-src https:; font-src https: data:; worker-src blob:"
      response.headers["Cache-Control"] = "no-store"
      render inline: File.read(path), layout: false, content_type: "text/html"
    end

    def create
      return render_error(:disabled, 503) if !SiteSetting.feedback_enabled

      content = sanitize_text(params[:feedback_content])
      contact = sanitize_text(params[:feedback_contact]).gsub(/\s+/, " ")
      app_version = sanitize_text(params[:app_version]).truncate(APP_VERSION_MAX_LENGTH, omission: "")
      app_platform = sanitize_text(params[:app_platform]).truncate(APP_PLATFORM_MAX_LENGTH, omission: "")
      app_id = sanitize_text(params[:app_id]).truncate(APP_ID_MAX_LENGTH, omission: "")
      app_install_channel =
        sanitize_text(params[:app_install_channel]).truncate(APP_INSTALL_CHANNEL_MAX_LENGTH, omission: "")
      app_locale = sanitize_text(params[:app_locale]).truncate(APP_LOCALE_MAX_LENGTH, omission: "")
      involves_child = truthy?(params[:feedback_child_safety])
      involves_sexual_content = truthy?(params[:feedback_sexual_content])
      involves_politics = truthy?(params[:feedback_political])
      involves_other = truthy?(params[:feedback_other])
      is_bug = truthy?(params[:feedback_bug])
      is_feature = truthy?(params[:feedback_feature])

      return render_error(:content_blank, 422) if content.blank?
      return render_error(:content_too_short, 422) if content.length < SiteSetting.feedback_min_length
      return render_error(:content_too_long, 422) if content.length > SiteSetting.feedback_max_length
      return render_error(:contact_too_long, 422) if contact.length > CONTACT_MAX_LENGTH

      verify_captcha_if_required!
      enforce_rate_limits!

      issue_title = IssueBuilder.title(content)
      platform_label = IssueBuilder.platform_label(app_platform)
      issue =
        CnbClient.create_issue(
          title: issue_title,
          labels: platform_label.present? ? [platform_label] : [],
          body:
            IssueBuilder.body(
              content: content,
              contact: contact,
              user: current_user,
              app_version: app_version,
              app_platform: app_platform,
              app_id: app_id,
              app_install_channel: app_install_channel,
              app_locale: app_locale,
              involves_child: involves_child,
              involves_sexual_content: involves_sexual_content,
              involves_politics: involves_politics,
              involves_other: involves_other,
              is_bug: is_bug,
              is_feature: is_feature,
              host: Discourse.base_url,
            ),
          invisible: SiteSetting.feedback_cnb_issue_private,
        )

      extra_labels = []
      extra_labels << IssueBuilder::BUG_LABEL if is_bug
      extra_labels << IssueBuilder::FEATURE_LABEL if is_feature
      extra_labels << IssueBuilder::CHILD_SAFETY_LABEL if involves_child
      extra_labels << IssueBuilder::SEXUAL_CONTENT_LABEL if involves_sexual_content
      extra_labels << IssueBuilder::POLITICAL_LABEL if involves_politics
      extra_labels << IssueBuilder::OTHER_LABEL if involves_other
      if extra_labels.any?
        # Best effort: the issue body already says which flag is set; labels
        # are added on a separate request so a missing label never loses the
        # report. Create the labels in the repository once (see README).
        CnbClient.add_labels(issue[:number], extra_labels)
      end

      begin
        Notifier.notify(title: issue_title, url: issue[:url])
      rescue => e
        # Notification is best effort: the issue already exists, so a bad
        # recipient configuration must not turn a successful submission into
        # an error for the user.
        Rails.logger.warn("[feedback] notification failed: #{e.class}")
      end

      render json: {
               success: true,
               issue_number: issue[:number],
               receipt: receipt_for(issue[:number]),
             }
    rescue Captcha::VerificationFailed
      render_error(:captcha_failed, 422)
    rescue Captcha::NotConfigured
      render_error(:captcha_not_configured, 503)
    rescue Captcha::Unavailable
      render_error(:captcha_unavailable, 503)
    rescue CnbClient::NotConfigured
      render_error(:delivery_not_configured, 503)
    rescue CnbClient::Unauthorized
      render_error(:delivery_unauthorized, 502)
    rescue CnbClient::Rejected
      render_error(:delivery_failed, 502)
    rescue CnbClient::Unavailable
      render_error(:delivery_unavailable, 503)
    rescue RateLimiter::LimitExceeded
      render_error(:rate_limited, 429)
    rescue => e
      Rails.logger.error("[feedback] submission failed: #{e.class}")
      render_error(:internal_error, 500)
    end

    # 按议题编号查询处理结果。只返回状态与服务端配置的标签（含颜色），
    # 不返回标题、正文、作者或评论：私密议题里可能有用户的个人信息。
    def issue_status
      return render_error(:disabled, 503) if !SiteSetting.feedback_enabled

      number = params[:number].to_s
      return render_error(:status_not_found, 404) if !valid_receipt?(number, params[:receipt].to_s)

      rate_limit!("feedback-status-#{request.remote_ip}", SiteSetting.feedback_status_rate_limit)
      status = CnbClient.issue_status(number)
      render json: { success: true, issue: status }
    rescue CnbClient::NotFound
      render_error(:status_not_found, 404)
    rescue CnbClient::NotConfigured
      render_error(:delivery_not_configured, 503)
    rescue CnbClient::Unauthorized
      render_error(:delivery_unauthorized, 502)
    rescue CnbClient::Rejected
      render_error(:delivery_failed, 502)
    rescue CnbClient::Unavailable
      render_error(:delivery_unavailable, 503)
    rescue RateLimiter::LimitExceeded
      render_error(:rate_limited, 429)
    rescue => e
      Rails.logger.error("[feedback] status lookup failed: #{e.class}")
      render_error(:internal_error, 500)
    end

    private

    def receipt_secret
      # 优先使用插件自己的 receipt 密钥；未配置时回退到 CNB token（它同样是
      # 插件配置里的服务端秘密），不再使用 Discourse 的 secret_key_base。
      SiteSetting.feedback_receipt_secret.presence || SiteSetting.feedback_cnb_token
    end

    def receipt_for(number)
      secret = receipt_secret.to_s
      return "" if secret.blank?

      OpenSSL::HMAC.hexdigest("SHA256", secret, "discourse-feedback:#{number}")[0, 32]
    end

    def valid_receipt?(number, receipt)
      return false if !number.match?(/\A\d+\z/) || receipt.blank?

      ActiveSupport::SecurityUtils.secure_compare(receipt, receipt_for(number))
    end

    def truthy?(value)
      %w[1 true yes on].include?(sanitize_text(value).downcase)
    end

    def verify_captcha_if_required!
      return if !SiteSetting.feedback_require_captcha

      raise Captcha::NotConfigured if !Captcha.configured?

      Captcha.verify!(params[:captcha_token].to_s, remote_ip: request.remote_ip)
    end

    def enforce_rate_limits!
      rate_limit!("feedback-ip-#{request.remote_ip}", SiteSetting.feedback_ip_rate_limit)
      if current_user.present?
        rate_limit!("feedback-user-#{current_user.id}", SiteSetting.feedback_user_rate_limit)
      end
    end

    def rate_limit!(key, limit)
      RateLimiter.new(nil, key, limit, 1.hour).performed!
    end

    def sanitize_text(value)
      text = ActionController::Base.helpers.strip_tags(value.to_s)
      text = text.gsub("\r\n", "\n").gsub("\r", "\n")
      text.gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/, "").strip
    end

    def render_error(code, status)
      render json: { success: false, error: "feedback.#{code}" }, status: status
    end
  end
end
