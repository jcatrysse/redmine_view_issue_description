# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # The related issues of an issue follow its page. One relation stands on the
    # page of both its issues, so it is refused when the user may open neither.
    module IssueRelationsControllerPatch
      private

      # before_action after core's find_issue and authorize, or find_relation.
      def vid_authorize_relations
        issues = @issue ? [@issue] : [@relation.issue_from, @relation.issue_to].compact
        render_403 if issues.none? { |issue| issue.detail_access_granted?(User.current) }
      end
    end
  end
end

unless IssueRelationsController <= RedmineViewIssueDescription::Patches::IssueRelationsControllerPatch
  IssueRelationsController.include(RedmineViewIssueDescription::Patches::IssueRelationsControllerPatch)
  IssueRelationsController.before_action :vid_authorize_relations
end
