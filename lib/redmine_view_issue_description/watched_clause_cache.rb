# frozen_string_literal: true

module RedmineViewIssueDescription
  # Per-request memo of the watched-issues part of Issue.visible_condition
  # (issue lists, gantt, my page, search and activity each build that condition,
  # often several times per page), and of the memberships that decide per issue
  # who may open it. ActiveSupport::CurrentAttributes is reset by
  # Rails around every request and job. Any change to what the condition reads
  # (memberships, roles and their permissions, enabled modules, trackers,
  # projects) clears it at once, so a request that changes them never reads a
  # stale condition.
  class WatchedClauseCache < ActiveSupport::CurrentAttributes
    attribute :clauses, :memberships, :first_projects, :reading, :watched_ids, :allowed_roles, :granted

    # The most watched issues, groups included, a query names by id (Issue.vid_watched_sql).
    # Measured with 100,000 issues: up to here no page gets measurably slower, at 30,000 the search does.
    NAMED_IDS = 5000

    def self.fetch(key)
      self.clauses ||= {}
      return clauses[key] if clauses.key?(key)

      clauses[key] = yield
    end

    # The memberships of the user by project id, with their roles, projects and
    # enabled modules. Read fresh, not through the association of the user object,
    # which would outlive a clear.
    def self.memberships_of(user)
      self.memberships ||= {}
      memberships[user.id] ||= user.memberships.preload(:roles, project: :enabled_modules).index_by(&:project_id)
    end

    # The membership of the user in the project, nil when there is none or when it
    # is left to core: the first project asked about, unless all memberships are
    # loaded already. A mail asks many users about one project.
    def self.membership(user, project)
      unless memberships && memberships[user.id]
        self.first_projects ||= {}
        return if (first_projects[user.id] ||= project.id) == project.id
      end
      memberships_of(user)[project.id]
    end

    # Whether what the user may do and watches can be read at once and kept: in a request
    # that only reads, for the user who asks. The issue page also asks for each watcher
    # whether they see the issue, which takes less than all their projects.
    def self.reading_for?(user)
      !!reading && user.id == User.current.id
    end

    # The ids of the issues the user, or a group of the user, watches; kept in a
    # request that only reads.
    def self.watched_issue_ids(user)
      return watched_ids[user.id] if watched_ids&.key?(user.id)

      ids = Watcher.where(watchable_type: 'Issue', user_id: [user.id, *user.group_ids]).pluck(:watchable_id).to_set
      self.watched_ids = (watched_ids || {}).merge(user.id => ids) if reading_for?(user)
      ids
    end

    # The roles of the user by project id, for the projects where Redmine grants them the
    # permission (Project.allowed_to_condition); one query, kept in a request that only
    # reads. Not for an OAuth sign-in: its scope narrows the roles.
    def self.roles_by_project(user, permission)
      return unless reading_for?(user) && !user.authorized_by_oauth?

      self.allowed_roles ||= {}
      allowed_roles[[user.id, permission]] ||= begin
        roles = Hash.new { |hash, project_id| hash[project_id] = [] }
        user.project_ids_by_role.each { |role, project_ids| project_ids.each { |id| roles[id] << role } }
        granted = Project.where(Project.allowed_to_condition(user, permission)).pluck(:id)
        granted.index_with { |id| roles.fetch(id) { [user.builtin_role] } }
      end
    end

    # The same for the projects the user is a member of, in any request.
    def self.member_roles(user, permission)
      granted = roles_by_project(user, permission)
      return granted.slice(*user.project_ids) if granted

      memberships_of(user).select { |_, member| Issue.vid_allowed_in_membership?(user, permission, member.project, member.roles) }
                          .transform_values(&:roles)
    end

    # The same for whether the user may read the description of issues that are alike.
    def self.granting(user, alike)
      return yield unless reading_for?(user) && !user.authorized_by_oauth?

      answers = ((self.granted ||= {})[user.id] ||= {})
      answers.fetch(alike) { answers[alike] = yield }
    end

    # Whether the user has view_issues in a project too, given their roles there when these
    # grant view_watched_issues by roles_by_project: both permissions ask the same of the
    # project, so the roles decide without another query.
    def self.view_issues_too?(roles)
      roles.any? { |role| role.allowed_to?(:view_issues) }
    end

    # The projects the user is a member of with both permissions, with their roles.
    def self.member_watching_roles(user)
      watching = member_roles(user, :view_watched_issues)
      return watching.select { |_, roles| view_issues_too?(roles) } if roles_by_project(user, :view_watched_issues)

      watching.slice(*member_roles(user, :view_issues).keys)
    end

    def self.clear
      self.clauses = nil
      self.memberships = nil
      self.first_projects = nil
      self.watched_ids = nil
      self.allowed_roles = nil
      self.granted = nil
    end

    # Project#enabled_module_names= deletes the modules left out without callbacks.
    module ClearOnModuleChange
      def enabled_module_names=(names)
        super
      ensure
        RedmineViewIssueDescription::WatchedClauseCache.clear
      end
    end
  end
end

[Member, MemberRole, Role, EnabledModule, Tracker, Project, Watcher].each do |model|
  model.after_save { RedmineViewIssueDescription::WatchedClauseCache.clear }
  model.after_destroy { RedmineViewIssueDescription::WatchedClauseCache.clear }
end

Project.prepend(RedmineViewIssueDescription::WatchedClauseCache::ClearOnModuleChange)

# Each controller request starts with an empty memo. Rails resets
# CurrentAttributes around every request through its executor, but functional
# tests (ActionController::TestCase) run requests without it, so the memo of one
# request reached the next and query counts depended on what came before. The
# notification fires for every controller, also those loaded before this file.
# Only a GET may take the watched issues and the rights per project from the memo:
# Redmine deletes watchers without callbacks, so everything that writes, and every
# job and mail, asks the database.
unless defined?(RedmineViewIssueDescription::WATCHED_CLAUSE_CACHE_RESET)
  RedmineViewIssueDescription::WATCHED_CLAUSE_CACHE_RESET =
    [
      ActiveSupport::Notifications.subscribe('start_processing.action_controller') do |*, payload|
        RedmineViewIssueDescription::WatchedClauseCache.clear
        RedmineViewIssueDescription::WatchedClauseCache.reading = payload[:method] == 'GET'
      end,
      ActiveSupport::Notifications.subscribe('process_action.action_controller') do
        RedmineViewIssueDescription::WatchedClauseCache.clear
        RedmineViewIssueDescription::WatchedClauseCache.reading = nil
      end
    ]
end
