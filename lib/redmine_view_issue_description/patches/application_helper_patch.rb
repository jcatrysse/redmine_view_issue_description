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

      # Without the link: the same text as core builds.
      def link_to_issue(issue, options = {})
        return super if vid_issue_openable?(issue)

        text = options[:tracker] == false ? "##{issue.id}" : "#{issue.tracker} ##{issue.id}"
        unless options[:subject] == false
          subject = options[:truncate] ? issue.subject.truncate(options[:truncate]) : issue.subject
          text = "#{text}: #{subject}"
        end
        h(options[:project] ? "#{issue.project} - #{text}" : text)
      end

      private

      ISSUE_LINK_RE = %r{<a class="issue [^>]*href="[^"]*/issues/(\d+)[^"]*"[^>]*>(.*?)</a>}m
      private_constant :ISSUE_LINK_RE

      # #123, ##123 and #123#note-4 in a text: core turns them into links with the
      # class of the issue. Each issue is looked up once per view, also when many notes
      # name it, and those in the notes of the page all together.
      def parse_redmine_links(text, *args)
        super
        ids = text.scan(ISSUE_LINK_RE).map(&:first).uniq
        return if ids.empty? || User.current.admin?

        openable = ((@vid_openable_links ||= {})[User.current.id] ||= {})
        unknown = ids - openable.keys
        if unknown.any?
          in_notes = @journals.to_a.grep(Journal).flat_map { |journal| journal.notes.to_s.scan(/#(\d+)/).flatten }
          issues = Issue.where(id: unknown | (in_notes - openable.keys)).preload(:project, :tracker)
          issues.each { |issue| openable[issue.id.to_s] = vid_issue_openable?(issue) }
        end
        text.gsub!(ISSUE_LINK_RE) { |link| openable[$1] == false ? $2 : link }
      end

      # An event of the activity or the search results: false when it leads to an
      # issue the user may not open. Events of other plugins (a ticket or a reply of
      # the helpdesk) name their issue themselves or through their journal.
      def vid_event_openable?(event)
        url = event.event_url
        return true unless url.is_a?(Hash) && url[:controller] == 'issues' && url[:action] == 'show'

        issue = event if event.is_a?(Issue)
        issue ||= event.issue if event.respond_to?(:issue)
        issue ||= event.journal.issue if event.respond_to?(:journal) && event.journal
        issue.nil? || vid_issue_openable?(issue)
      end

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

    # A changed description, in an issue mail or the changes feed: no link to its diff.
    module IssuesHelperPatch
      def show_detail(detail, no_html = false, options = {})
        return super if no_html || detail.property != 'attr' || detail.prop_key != 'description' ||
                        vid_issue_openable?(detail.journal.journalized)

        before, after = l(:text_journal_changed_no_detail, label: '|').split('|', 2)
        safe_join([before, content_tag('strong', l(:field_description)), after])
      end
    end

    # The issue lists: core links the number and the subject to the issue.
    module QueriesHelperPatch
      def column_value(column, item, value)
        return super unless item.is_a?(Issue) && [:id, :subject].include?(column.name)

        vid_issue_openable?(item) ? super : h(value)
      end
    end

    # The context menu of the issue lists: what the plugin refuses for the issue is
    # disabled, as core does without the permission. For one issue that is its form,
    # its copy and every change; for several the copy and every change that would open it.
    module ContextMenusHelperPatch
      def context_menu_link(name, url, options = {})
        vid_refused_change?(url) ? super(name, url, options.merge(disabled: true)) : super
      end

      private

      def vid_refused_change?(url)
        @vid_refused_urls ||=
          if @issues.blank? || @issues.all? { |issue| vid_issue_openable?(issue) }
            []
          elsif @issue
            [issue_path(@issue), edit_issue_path(@issue), project_copy_issue_path(@project, @issue)]
          else
            [bulk_edit_issues_path(ids: @issue_ids, copy: '1')] + vid_self_assignment_urls + vid_opening_tracker_urls
          end
        @vid_refused_urls.include?(@issue ? url.to_s.split('?').first : url)
      end

      def vid_self_assignment_urls
        @assignables.to_a.select { |assignee| User.current.is_or_belongs_to?(assignee) }.map do |assignee|
          bulk_update_issues_path(ids: @issue_ids, issue: { assigned_to_id: assignee }, back_url: @back)
        end
      end

      # As IssuesController#vid_authorize_opening_change, on records that are not saved
      def vid_opening_tracker_urls
        closed = Issue.where(id: @issues.reject { |issue| vid_issue_openable?(issue) }).preload(:project, :tracker).to_a
        opening = @trackers.to_a.select do |tracker|
          closed.any? do |issue|
            issue.tracker = tracker
            vid_issue_openable?(issue)
          end
        end
        opening.map { |tracker| bulk_update_issues_path(ids: @issue_ids, issue: { tracker_id: tracker }, back_url: @back) }
      end
    end

    # Watch in the context menu is disabled when WatchersController refuses it
    module WatchersHelperPatch
      def watcher_link(objects, user)
        issues = controller_path.start_with?('context_menus') ? Array.wrap(objects).grep(Issue) : []
        return super if issues.all? { |issue| vid_issue_openable?(issue) } || Watcher.any_watched?(issues, user)

        context_menu_link sprite_icon('watch', l(:button_watch)), '#', class: 'icon icon-fav-off', disabled: true
      end
    end
  end
end

ApplicationHelper.prepend(RedmineViewIssueDescription::Patches::ApplicationHelperPatch)
IssuesHelper.prepend(RedmineViewIssueDescription::Patches::IssuesHelperPatch)
QueriesHelper.prepend(RedmineViewIssueDescription::Patches::QueriesHelperPatch)
ContextMenusHelper.prepend(RedmineViewIssueDescription::Patches::ContextMenusHelperPatch)
WatchersHelper.prepend(RedmineViewIssueDescription::Patches::WatchersHelperPatch)
