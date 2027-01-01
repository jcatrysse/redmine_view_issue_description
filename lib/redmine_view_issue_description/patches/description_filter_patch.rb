# frozen_string_literal: true

require_dependency 'issue_query'

module RedmineViewIssueDescription
  module Patches
    # A filter on the description reads it only of the issues the user may open, as
    # the search does: with every operator the others are not in that list. The list
    # itself, its exports, the API and the board of redmine_agile ask the same query.
    module DescriptionFilterPatch
      def sql_for_description_field(field, operator, value)
        sql = sql_for_field(field, operator, value, Issue.table_name, field)
        "((#{sql}) AND #{Issue.vid_openable_condition(User.current)})"
      end
    end
  end
end

[IssueQuery, 'AgileQuery'.safe_constantize].compact.each do |query|
  query.include(RedmineViewIssueDescription::Patches::DescriptionFilterPatch)
end
