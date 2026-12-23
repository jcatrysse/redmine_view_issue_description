# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # redmine_agile can show the last comment of an issue on its card: only to a
    # user who may open that issue.
    module AgileLastCommentPatch
      def issue_last_comment(issue, options = {})
        comment = super
        comment if comment && vid_openable_card?(issue)
      end

      private

      # Checked at once for every issue whose last comment the query loaded.
      def vid_openable_card?(issue)
        @vid_openable_cards ||= {}
        unless @vid_openable_cards.key?(issue.id)
          ids = (@last_comments || {}).keys | [issue.id]
          openable = Issue.vid_openable_ids(Issue.where(id: ids).to_a, User.current).to_set
          ids.each { |id| @vid_openable_cards[id] = openable.include?(id) }
        end
        @vid_openable_cards[issue.id]
      end
    end
  end
end

if defined?(AgileQuery) && !(AgileQuery <= RedmineViewIssueDescription::Patches::AgileLastCommentPatch)
  AgileQuery.prepend(RedmineViewIssueDescription::Patches::AgileLastCommentPatch)
end
