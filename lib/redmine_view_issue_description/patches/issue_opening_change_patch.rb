# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # Every page that changes an issue for its user goes through safe_attributes=.
    # The user of the request may not open the issue for themselves there, with a
    # change of its tracker, project, private flag or assignee: the save is refused.
    # Automatic changes, mail and subtasks that go along with their parent do not
    # come here as the user of the request.
    module IssueOpeningChangePatch
      def safe_attributes_with_vid(attrs, user = User.current)
        return safe_attributes_without_vid(attrs, user) unless persisted? && user == RequestUser.user

        open_before = detail_access_granted?(user)
        if @vid_closed_at_start.nil? || !has_changes_to_save?
          @vid_closed_at_start = !open_before
          @vid_opening_change = false
        end
        safe_attributes_without_vid(attrs, user)
        open_after = detail_access_granted?(user)
        @vid_opening_change = open_after && @vid_closed_at_start if open_before != open_after
      end

      def vid_validate_opening_change
        errors.add :base, I18n.t(:error_vid_change_opens_issue) if @vid_opening_change
      end
    end
  end
end

Issue.include(RedmineViewIssueDescription::Patches::IssueOpeningChangePatch)
RedmineViewIssueDescription::PrependChain.wrap(Issue, :IssueSafeAttributes, :safe_attributes=,
                                               with: :safe_attributes_with_vid, without: :safe_attributes_without_vid)
Issue.validate :vid_validate_opening_change
