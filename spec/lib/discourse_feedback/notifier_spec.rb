# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseFeedback::Notifier do
  fab!(:admin)
  fab!(:user)
  fab!(:group)

  before do
    SiteSetting.default_locale = "zh_CN"
    SiteSetting.feedback_notify_enabled = true
    SiteSetting.feedback_notify_users = [user.username, admin.username]
    SiteSetting.feedback_notify_groups = group.id.to_s
    SiteSetting.feedback_notify_admins = true

    group.add(user)
    group.add(admin)

    allow(PostCreator).to receive(:create!)
  end

  it "deduplicates a user found in users, groups and admins" do
    recipients =
      described_class.recipients_for(
        usernames: [user.username, admin.username],
        group_ids: [group.id],
        admins: true,
      )

    expect(recipients.map(&:id).sort).to eq([user.id, admin.id].sort)
  end

  it "sends exactly one private message per unique user" do
    described_class.notify(title: "测试议题", url: "https://cnb.cool/example/issues/3")

    expect(PostCreator).to have_received(:create!).twice
    expect(PostCreator).to have_received(:create!).with(
      Discourse.system_user,
      hash_including(
        archetype: Archetype.private_message,
        target_usernames: [user.username],
        raw: include("议题名称：测试议题", "议题地址：https://cnb.cool/example/issues/3"),
      ),
    )
    expect(PostCreator).to have_received(:create!).with(
      Discourse.system_user,
      hash_including(
        archetype: Archetype.private_message,
        target_usernames: [admin.username],
      ),
    )
  end

  it "does nothing when notifications are disabled" do
    SiteSetting.feedback_notify_enabled = false

    expect(described_class.notify(title: "测试议题", url: "https://cnb.cool/example/issues/3")).to eq(0)
    expect(PostCreator).not_to have_received(:create!)
  end

  it "keeps going when one recipient cannot receive a message" do
    allow(PostCreator).to receive(:create!).and_raise(StandardError, "blocked")

    expect(described_class.notify(title: "测试议题", url: "https://cnb.cool/example/issues/3")).to eq(0)
  end
end
