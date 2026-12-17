# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require "openssl"

module ::DiscourseFeedback
  # Verifies a captcha token with the provider configured in the official
  # discourse-captcha plugin. Feedback is refused unless the site both enables
  # and fully configures captcha support.
  class Captcha
    class Error < StandardError
    end
    class NotConfigured < Error
    end
    class VerificationFailed < Error
    end
    class Unavailable < Error
    end

    HCAPTCHA = "hcaptcha"
    RECAPTCHA_V2 = "recaptcha_v2"
    RECAPTCHA_V3 = "recaptcha_v3"
    # recaptcha v3 scores are bound to an action; the feedback page executes
    # this action instead of the signup action used by account registration.
    RECAPTCHA_ACTION = "feedback"
    HCAPTCHA_VERIFY_URL = "https://hcaptcha.com/siteverify"
    RECAPTCHA_VERIFY_URL = "https://www.google.com/recaptcha/api/siteverify"
    TIMEOUT_SECONDS = 5

    class << self
      def enabled?
        SiteSetting.respond_to?(:discourse_captcha_enabled) &&
          SiteSetting.discourse_captcha_enabled &&
          provider.in?([HCAPTCHA, RECAPTCHA_V2, RECAPTCHA_V3])
      end

      def provider
        return nil unless SiteSetting.respond_to?(:discourse_captcha_provider)

        SiteSetting.discourse_captcha_provider.to_s
      end

      # Whether the site has a provider, a public site key and a secret. A
      # missing key is treated as "not configured" rather than as a captcha
      # failure, so the app can show an actionable message.
      def configured?
        return false if !enabled?

        secret, _url, site_key = configuration
        secret.present? && site_key.present?
      rescue NotConfigured
        false
      end

      # 公开的 site key（只用于客户端渲染验证码，不含 secret）。
      def site_key
        return nil if !configured?

        _secret, _url, key = configuration
        key.presence
      end

      def verify!(token, remote_ip: nil)
        raise NotConfigured if !configured?
        raise VerificationFailed if token.blank?

        secret, url, site_key = configuration
        raise NotConfigured if secret.blank? || site_key.blank?

        response = post_verification(url, secret, token, remote_ip)
        raise Unavailable if !response.is_a?(Net::HTTPSuccess)

        json = parse_json(response.body)
        raise Unavailable if json.nil?
        raise VerificationFailed if json["success"] != true

        verify_recaptcha_v3!(json) if provider == RECAPTCHA_V3

        true
      end

      private

      def configuration
        case provider
        when HCAPTCHA
          [SiteSetting.hcaptcha_secret_key, HCAPTCHA_VERIFY_URL, SiteSetting.hcaptcha_site_key]
        when RECAPTCHA_V2
          [
            SiteSetting.recaptcha_v2_secret_key,
            RECAPTCHA_VERIFY_URL,
            SiteSetting.recaptcha_v2_site_key,
          ]
        when RECAPTCHA_V3
          [
            SiteSetting.recaptcha_v3_secret_key,
            RECAPTCHA_VERIFY_URL,
            SiteSetting.recaptcha_v3_site_key,
          ]
        else
          raise NotConfigured
        end
      end

      def verify_recaptcha_v3!(json)
        raise VerificationFailed if json["action"] != RECAPTCHA_ACTION

        threshold =
          if SiteSetting.respond_to?(:recaptcha_v3_score_threshold)
            SiteSetting.recaptcha_v3_score_threshold.to_f
          else
            0.5
          end

        score = json["score"]
        raise VerificationFailed if !score.is_a?(Numeric) || score < threshold
      end

      def post_verification(url, secret, token, remote_ip)
        uri = URI.parse(url)
        params = { "secret" => secret.to_s, "response" => token.to_s }
        params["remoteip"] = remote_ip.to_s if remote_ip.present?

        FinalDestination::HTTP.start(
          uri.hostname,
          uri.port,
          use_ssl: uri.scheme == "https",
          open_timeout: TIMEOUT_SECONDS,
          read_timeout: TIMEOUT_SECONDS,
          write_timeout: TIMEOUT_SECONDS,
        ) do |http|
          request = FinalDestination::HTTP::Post.new(uri.request_uri)
          request.set_form_data(params)
          http.request(request)
        end
      rescue Timeout::Error,
             SocketError,
             SystemCallError,
             OpenSSL::SSL::SSLError,
             Net::ProtocolError,
             Net::HTTPBadResponse,
             IOError
        raise Unavailable
      end

      def parse_json(body)
        JSON.parse(body.to_s)
      rescue JSON::ParserError
        nil
      end
    end
  end
end
