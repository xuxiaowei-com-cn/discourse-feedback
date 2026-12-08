# frozen_string_literal: true

# name: discourse-feedback
# about: In-app feedback for the ForumDock app: verify the site captcha, create a private CNB issue, and optionally notify admins by private message.
# version: 0.1.0
# authors: 徐晓伟<xuxiaowei@xuxiaowei.com.cn>
# url: https://cnb.cool/xuxiaowei.com.cn/discourse-feedback
# required_version: 3.2.0

enabled_site_setting :feedback_enabled

# Feedback bodies and contact details are personal data. Keep them out of
# Rails request logs as well as out of Discourse storage.
Rails.application.config.filter_parameters += %i[feedback_content feedback_contact captcha_token]

module ::DiscourseFeedback
  PLUGIN_NAME = "discourse-feedback"
end

require_relative "lib/discourse_feedback/engine"

after_initialize do
  require_relative "lib/discourse_feedback/captcha"
  require_relative "lib/discourse_feedback/cnb_client"
  require_relative "lib/discourse_feedback/issue_builder"
  require_relative "lib/discourse_feedback/notifier"
end
