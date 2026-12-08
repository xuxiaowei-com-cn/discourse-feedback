# frozen_string_literal: true

DiscourseFeedback::Engine.routes.draw do
  get "/config" => "feedback#public_config"
  get "/captcha" => "feedback#captcha"
  get "/issues/:number" => "feedback#issue_status"
  post "/" => "feedback#create"
end

Discourse::Application.routes.draw { mount ::DiscourseFeedback::Engine, at: "feedback" }
