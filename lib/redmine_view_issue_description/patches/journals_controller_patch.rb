# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # The history of an issue links to the diff of a change, and "Quote" puts the
    # description or a note of the issue into a reply. Whoever may not open the
    # issue sees none of that on its page, so all of it, and editing a note, is
    # refused as the page is. Private notes stay as core has them.
    module JournalsControllerPatch
      private

      # before_action after core's find_journal / find_issue and authorize.
      def vid_authorize_journal
        # core does not check that a quoted note belongs to the issue
        quoted = Journal.visible.find_by(id: params[:journal_id]) if action_name == 'new' && params[:journal_id]
        issues = [@issue, (@journal || quoted)&.issue].compact
        render_403 unless issues.all? { |issue| issue.detail_access_granted?(User.current) }
      end
    end
  end
end

unless JournalsController.ancestors.include?(RedmineViewIssueDescription::Patches::JournalsControllerPatch)
  JournalsController.include(RedmineViewIssueDescription::Patches::JournalsControllerPatch)
  JournalsController.before_action :vid_authorize_journal, only: [:diff, :new, :edit, :update]
end
