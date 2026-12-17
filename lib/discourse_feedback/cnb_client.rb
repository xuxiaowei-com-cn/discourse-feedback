# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require "openssl"

module ::DiscourseFeedback
  # Creates a feedback issue through the CNB OpenAPI. This is the only place
  # that talks to CNB; the controller and the notifier never see the token.
  class CnbClient
    class Error < StandardError
    end
    class NotConfigured < Error
    end
    class Unauthorized < Error
    end
    class Rejected < Error
    end
    class Unavailable < Error
    end
    class NotFound < Error
    end

    TIMEOUT_SECONDS = 8
    REPO_PATTERN = %r{\A[^/\s]+/[^/\s]+\z}

    class << self
      # @return [Hash] { number:, url: }
      def create_issue(title:, body:, invisible: true, labels: [])
        repo = SiteSetting.feedback_cnb_repo.to_s.strip
        token = SiteSetting.feedback_cnb_token.to_s.strip
        raise NotConfigured if repo.blank? || token.blank? || !repo.match?(REPO_PATTERN)
        raise NotConfigured if SiteSetting.feedback_platform.to_s != "cnb"

        uri = issue_api_uri(repo)
        request = FinalDestination::HTTP::Post.new(uri)
        request["Authorization"] = token
        request["Accept"] = "application/vnd.cnb.api+json"
        request["Content-Type"] = "application/json"
        payload = { title: title, body: body, invisible: invisible }
        payload[:labels] = labels if labels.present?
        request.body = payload.to_json

        response =
          FinalDestination::HTTP.start(
            uri.hostname,
            uri.port,
            use_ssl: uri.scheme == "https",
            open_timeout: TIMEOUT_SECONDS,
            read_timeout: TIMEOUT_SECONDS,
            write_timeout: TIMEOUT_SECONDS,
          ) { |http| http.request(request) }

        code = response.code.to_i
        case code
        when 200, 201
          payload = parse_json(response.body)
          number = payload.is_a?(Hash) ? payload["number"].to_s : ""
          raise Rejected if number.blank?

          { number: number, url: issue_url(repo, number) }
        when 401, 403
          Rails.logger.warn("[feedback] CNB rejected the token (HTTP #{code})")
          raise Unauthorized
        when 400..499
          Rails.logger.warn("[feedback] CNB rejected the issue (HTTP #{code})")
          raise Rejected
        else
          Rails.logger.warn("[feedback] CNB returned HTTP #{code}")
          raise Unavailable
        end
      rescue NotConfigured
        raise
      rescue Unauthorized, Rejected, Unavailable
        raise
      rescue URI::InvalidURIError
        raise NotConfigured
      rescue Timeout::Error,
             SocketError,
             SystemCallError,
             OpenSSL::SSL::SSLError,
             Net::ProtocolError,
             Net::HTTPBadResponse,
             IOError,
             JSON::ParserError => e
        Rails.logger.warn("[feedback] CNB request failed: #{e.class}")
        raise Unavailable
      end

      # Adds labels to an existing issue. Best effort: returns false instead of
      # raising so a missing label does not make the user re-submit a report
      # that is already stored.
      def add_labels(number, labels)
        labels = Array(labels).map(&:to_s).reject(&:blank?)
        return true if labels.empty?

        repo = SiteSetting.feedback_cnb_repo.to_s.strip
        token = SiteSetting.feedback_cnb_token.to_s.strip
        return false if repo.blank? || token.blank? || !repo.match?(REPO_PATTERN)
        return false if !number.to_s.match?(/\A\d+\z/)

        base = SiteSetting.feedback_cnb_api_url.to_s.strip
        base = "https://api.cnb.cool" if base.blank?
        uri = URI.parse("#{base.sub(%r{/+\z}, "")}/#{repo}/-/issues/#{number}/labels")
        request = FinalDestination::HTTP::Post.new(uri)
        request["Authorization"] = token
        request["Accept"] = "application/vnd.cnb.api+json"
        request["Content-Type"] = "application/json"
        request.body = { labels: labels }.to_json

        response =
          FinalDestination::HTTP.start(
            uri.hostname,
            uri.port,
            use_ssl: uri.scheme == "https",
            open_timeout: TIMEOUT_SECONDS,
            read_timeout: TIMEOUT_SECONDS,
            write_timeout: TIMEOUT_SECONDS,
          ) { |http| http.request(request) }

        code = response.code.to_i
        return true if code == 200 || code == 201

        Rails.logger.warn("[feedback] CNB rejected labels (HTTP #{code})")
        false
      rescue => e
        Rails.logger.warn("[feedback] adding labels failed: #{e.class}")
        false
      end

      # Reads an issue and returns only the fields the feedback page needs.
      # The title, body, author and comments stay on CNB: the issue is private
      # and may contain personal data from the feedback.
      def issue_status(number)
        number = number.to_s
        repo = SiteSetting.feedback_cnb_repo.to_s.strip
        token = SiteSetting.feedback_cnb_token.to_s.strip
        raise NotConfigured if repo.blank? || token.blank? || !repo.match?(REPO_PATTERN)
        raise NotConfigured if SiteSetting.feedback_platform.to_s != "cnb"
        raise NotConfigured if !number.match?(/\A\d+\z/)

        base = SiteSetting.feedback_cnb_api_url.to_s.strip
        base = "https://api.cnb.cool" if base.blank?
        uri = URI.parse("#{base.sub(%r{/+\z}, "")}/#{repo}/-/issues/#{number}")
        request = FinalDestination::HTTP::Get.new(uri)
        request["Authorization"] = token
        request["Accept"] = "application/vnd.cnb.api+json"

        response =
          FinalDestination::HTTP.start(
            uri.hostname,
            uri.port,
            use_ssl: uri.scheme == "https",
            open_timeout: TIMEOUT_SECONDS,
            read_timeout: TIMEOUT_SECONDS,
            write_timeout: TIMEOUT_SECONDS,
          ) { |http| http.request(request) }

        code = response.code.to_i
        case code
        when 200
          payload = parse_json(response.body)
          raise Rejected if !payload.is_a?(Hash)

          {
            number: payload["number"].to_s,
            state: payload["state"].to_s,
            state_reason: payload["state_reason"].to_s,
            created_at: payload["created_at"].to_s,
            updated_at: payload["updated_at"].to_s,
            closed_at: payload["closed_at"].to_s,
            labels: labels_of(payload["labels"]),
          }
        when 404
          raise NotFound
        when 401, 403
          Rails.logger.warn("[feedback] CNB rejected the status token (HTTP #{code})")
          raise Unauthorized
        when 400..499
          Rails.logger.warn("[feedback] CNB rejected the status request (HTTP #{code})")
          raise Rejected
        else
          Rails.logger.warn("[feedback] CNB status returned HTTP #{code}")
          raise Unavailable
        end
      rescue NotConfigured, NotFound, Unauthorized, Rejected, Unavailable
        raise
      rescue URI::InvalidURIError
        raise NotConfigured
      rescue Timeout::Error,
             SocketError,
             SystemCallError,
             OpenSSL::SSL::SSLError,
             Net::ProtocolError,
             Net::HTTPBadResponse,
             IOError,
             JSON::ParserError => e
        Rails.logger.warn("[feedback] CNB status failed: #{e.class}")
        raise Unavailable
      end

      private

      def labels_of(labels)
        Array(labels)
          .map do |label|
            next if !label.is_a?(Hash)

            name = label["name"].to_s
            next if name.blank?

            {
              name: name,
              color: label["color"].to_s,
              description: label["description"].to_s,
            }
          end
          .compact
          .first(20)
      end

      def issue_api_uri(repo)
        base = SiteSetting.feedback_cnb_api_url.to_s.strip
        base = "https://api.cnb.cool" if base.blank?
        URI.parse("#{base.sub(%r{/+\z}, "")}/#{repo}/-/issues")
      end

      def issue_url(repo, number)
        base = SiteSetting.feedback_cnb_web_url.to_s.strip
        base = "https://cnb.cool" if base.blank?
        "#{base.sub(%r{/+\z}, "")}/#{repo}/-/issues/#{number}"
      end

      def parse_json(body)
        return nil if body.blank?

        JSON.parse(body)
      end
    end
  end
end
