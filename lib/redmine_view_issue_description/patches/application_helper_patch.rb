# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # No link to a page this plugin refuses: the text stays, as core does for the
    # name of a locked user.
    module ApplicationHelperPatch
      # Core links the age ("5 minutes ago") to the activity of the project.
      def time_tag(time)
        return super if time.nil? || @project.nil? || User.current.admin? ||
                        User.current.allowed_to?(:view_activities, @project)

        content_tag('abbr', distance_of_time_in_words(Time.now, time), title: format_time(time))
      end

      def link_to_issue(issue, options = {})
        vid_issue_openable?(issue) ? super : strip_links(super)
      end

      private

      # Issue#detail_access_granted?, without a query per issue in a list: the ids
      # the user watches (or a group of theirs) are read once per view.
      def vid_issue_openable?(issue)
        user = User.current
        return true if user.admin? || issue.description_access_granted?(user)
        return false unless user.logged?

        principal_ids = [user.id, *user.group_ids]
        return true if principal_ids.include?(issue.assigned_to_id)
        return false unless issue.tracker_permission_granted?(user, :view_watched_issues)

        @vid_watched_issue_ids ||= {}
        @vid_watched_issue_ids[user.id] ||=
          Watcher.where(watchable_type: 'Issue', user_id: principal_ids).pluck(:watchable_id).to_set
        @vid_watched_issue_ids[user.id].include?(issue.id)
      end
    end
  end
end

ApplicationHelper.prepend(RedmineViewIssueDescription::Patches::ApplicationHelperPatch)
