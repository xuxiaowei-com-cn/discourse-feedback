# frozen_string_literal: true

module ::DiscourseFeedback
  # Resolves the configured notification recipients and sends one private
  # message per unique user. Overlapping sources (custom users, groups and all
  # admins) are merged by user id so nobody receives the same feedback twice.
  module Notifier
    module_function

    # @return [Integer] number of unique recipients that were messaged
    def notify(title:, url:)
      return 0 if !SiteSetting.feedback_notify_enabled

      recipients = recipients_for(
        usernames: SiteSetting.feedback_notify_users,
        group_ids: SiteSetting.feedback_notify_groups_map,
        admins: SiteSetting.feedback_notify_admins,
      )

      delivered = 0
      recipients.each do |user|
        delivered += 1 if send_message(user, title, url)
      end
      delivered
    end

    # @return [Array<User>] unique, active, non-system users in source order
    def recipients_for(usernames: [], group_ids: [], admins: false)
      found = {}
      list_items(usernames).each do |name|
        user = User.find_by(username_lower: name.sub(/\A@/, "").downcase)
        add_recipient(found, user)
      end

      Group.where(id: Array(group_ids)).find_each do |group|
        group.users.find_each { |user| add_recipient(found, user) }
      end

      if admins
        User.admins.where(active: true).find_each { |user| add_recipient(found, user) }
      end

      found.values
    end

    # Discourse list settings normally return an array, but accept a plain
    # comma/newline separated string as well so a pasted value still works.
    def list_items(value)
      Array(value)
        .flat_map { |item| item.to_s.split(/[,\n]/) }
        .map(&:strip)
        .reject(&:blank?)
    end
    private_class_method :list_items

    def add_recipient(found, user)
      return if user.nil?
      return if user.id == Discourse::SYSTEM_USER_ID
      return if !user.active? || user.bot? || user.staged?
      return if found.key?(user.id)

      found[user.id] = user
    end
    private_class_method :add_recipient

    def send_message(user, title, url)
      I18n.with_locale(SiteSetting.default_locale) do
        PostCreator.create!(
          Discourse.system_user,
          archetype: Archetype.private_message,
          target_usernames: [user.username],
          title:
            I18n.t(
              "feedback.notifications.title",
              default: "New in-app feedback",
            ),
          raw:
            I18n.t(
              "feedback.notifications.body",
              title: title,
              url: url,
              default: "Issue title: %{title}\nIssue URL: %{url}",
            ),
        )
      end
      true
    rescue => e
      # Never log the message or the issue title: both can contain user text.
      Rails.logger.warn("[feedback] failed to notify #{user.username}: #{e.class}")
      false
    end
    private_class_method :send_message
  end
end
