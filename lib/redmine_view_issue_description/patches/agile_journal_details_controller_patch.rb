# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # redmine_agile shows the history of the status, the assignee and the progress of
    # an issue on pages of their own: refused as the page of the issue is.
    module AgileJournalDetailsControllerPatch
      private

      # before_action after the plugin's find_issue.
      def vid_authorize_history
        render_403 unless @issue.detail_access_granted?(User.current)
      end
    end
  end
end

if defined?(AgileJournalDetailsController) &&
   !(AgileJournalDetailsController <= RedmineViewIssueDescription::Patches::AgileJournalDetailsControllerPatch)
  AgileJournalDetailsController.include(RedmineViewIssueDescription::Patches::AgileJournalDetailsControllerPatch)
  AgileJournalDetailsController.before_action :vid_authorize_history
end
