# frozen_string_literal: true

module RedmineViewIssueDescription
  # The user who does the current request. User.current can be somebody else for
  # a part of it: automatic changes run as their own user. Rails resets it
  # around every request and job, and the mail handler does not set it (its
  # controller is no ApplicationController).
  class RequestUser < ActiveSupport::CurrentAttributes
    attribute :user

    module ApplicationControllerPatch
      def user_setup
        super
        RequestUser.user = User.current
      end
    end
  end
end

ApplicationController.prepend(RedmineViewIssueDescription::RequestUser::ApplicationControllerPatch)
