# frozen_string_literal: true

require_dependency 'issue'

module RedmineViewIssueDescription
  module Patches
    # The last notes of an issue (block column of the issue list, HTML, CSV and
    # PDF) are left empty for a user who may not open the issue.
    module IssueLastNotesPatch
      # Read without Issue.load_visible_last_notes.
      def last_notes
        super if @last_notes || detail_access_granted?(User.current)
      end
    end

    module IssueLoadLastNotesPatch
      def load_visible_last_notes(issues, user = User.current)
        super
        return if issues.empty? || user.admin?

        openable = vid_openable_ids(issues, user).to_set
        issues.each { |issue| issue.instance_variable_set(:@last_notes, '') unless openable.include?(issue.id) }
      end
    end
  end
end

unless Issue <= RedmineViewIssueDescription::Patches::IssueLastNotesPatch
  Issue.prepend(RedmineViewIssueDescription::Patches::IssueLastNotesPatch)
  Issue.singleton_class.prepend(RedmineViewIssueDescription::Patches::IssueLoadLastNotesPatch)
end
