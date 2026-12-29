# frozen_string_literal: true
require_dependency 'issue'

module RedmineViewIssueDescription
  module Patches
    # Search (/search, /search.json) neither shows nor matches the description
    # of an issue the user may not open (decision q3, 2026-10-07). The issue
    # stays findable through its subject, notes, custom fields and attachments,
    # as in the issue list, where its description is empty as well.
    module IssueSearchPatch
      DESCRIPTION_COLUMN = "#{Issue.table_name}.description"

      # The description counts only for the issues the user may open
      # (#search_token_match_statement), in the search core does anyway.
      def search_result_ranks_and_ids(tokens, user = User.current, projects = nil, options = {})
        return super if user.admin?

        previous = Thread.current[:vid_search_openable]
        Thread.current[:vid_search_openable] = vid_openable_condition(user)
        super
      ensure
        Thread.current[:vid_search_openable] = previous unless user.admin?
      end

      # The results shown (title and description of each issue) are loaded here.
      def search_results_from_ids(ids)
        issues = super
        user = User.current
        return issues if user.admin? || issues.empty?

        openable = vid_openable_ids(issues, user).to_set
        issues.each { |issue| issue.vid_hide_description! unless openable.include?(issue.id) }
        issues
      end

      private

      def search_token_match_statement(column, *)
        openable = Thread.current[:vid_search_openable] if column == DESCRIPTION_COLUMN
        openable ? "#{super} AND #{openable}" : super
      end
    end
  end
end

unless Issue.singleton_class.ancestors.include?(RedmineViewIssueDescription::Patches::IssueSearchPatch)
  Issue.singleton_class.prepend(RedmineViewIssueDescription::Patches::IssueSearchPatch)
end
