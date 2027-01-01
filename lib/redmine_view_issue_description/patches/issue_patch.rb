# frozen_string_literal: true
require_dependency 'issue'
require_relative '../prepend_chain'

module RedmineViewIssueDescription
  module Patches
    module IssuePatch
      module InstanceMethods
        def tracker_permission_granted?(user, permission, project_roles = nil)
          return false unless user
          return true if user.admin?

          roles = vid_roles_allowing(user, permission, project_roles)
          return true if roles.any? { |role| role.permissions_all_trackers?(permission) }

          roles.any? { |role| vid_tracker_allowed?(role, permission) }
        end

        # By id: the tracker itself is only needed when it is not in the database.
        def vid_tracker_allowed?(role, permission)
          id = respond_to?(:tracker_id) ? tracker_id : tracker&.id
          !id.nil? && role.permissions_tracker_ids?(permission, id)
        end

        # The roles of the user in the project (given, or read from the memberships
        # loaded once per request), none when user.allowed_to?(permission, project) is false.
        def vid_roles_allowing(user, permission, project_roles = nil)
          if project_roles || !defined?(RedmineViewIssueDescription::WatchedClauseCache)
            return vid_allowed_roles(user, permission, project, project_roles || user.roles_for_project(project))
          end

          granted = RedmineViewIssueDescription::WatchedClauseCache.roles_by_project(user, permission) if project
          return granted.fetch(project.id, []) if granted

          membership = self.class.vid_membership(user, project)
          roles = membership ? membership.roles.to_a : user.roles_for_project(project)
          vid_allowed_roles(user, permission, membership ? membership.project : project, roles)
        end

        def vid_allowed_roles(user, permission, project, roles)
          self.class.vid_allowed_in_membership?(user, permission, project, roles) ? roles : []
        end

        # In a request that only reads, the watched issues and the groups of the user
        # are read once instead of per issue. An unsaved issue has them in memory.
        def vid_reading?(user)
          defined?(RedmineViewIssueDescription::WatchedClauseCache) &&
            RedmineViewIssueDescription::WatchedClauseCache.reading_for?(user) && persisted?
        end

        # Reads the stored assignee: a plugin that hides the field from the user (redmine_issue_field_visibility)
        # makes the readers answer nil while a list is shown.
        def vid_assigned_to?(user)
          return user.is_or_belongs_to?(association(:assigned_to).reader) unless vid_reading?(user)

          assignee_id = self[:assigned_to_id]
          !assignee_id.nil? && (assignee_id == user.id || user.group_ids.include?(assignee_id))
        end

        def role_allows_issue_visibility?(role, user)
          visibility = role.respond_to?(:issues_visibility) ? role.issues_visibility.to_s : 'all'

          case visibility
          when 'all', ''
            true
          when 'default'
            !respond_to?(:is_private?) || !is_private? || (user.logged? && vid_written_by?(user))
          when 'own'
            vid_written_by?(user)
          else
            false
          end
        end

        # author_id first: the author is only loaded for the user's own issues
        def vid_written_by?(user)
          respond_to?(:author) && (!respond_to?(:author_id) || author_id == user.id) && user.is_or_belongs_to?(author)
        end

        def description_access_granted?(user, project_roles = nil)
          return false unless user
          return true if user.admin?
          return vid_description_granted?(user, project_roles) if project_roles || !vid_reading?(user)

          # Nothing else of the issue counts, so a list asks once for all that are alike.
          alike = [project_id, tracker_id, is_private, author_id == user.id]
          RedmineViewIssueDescription::WatchedClauseCache.granting(user, alike) { vid_description_granted?(user) }
        end

        def vid_description_granted?(user, project_roles = nil)
          roles = vid_roles_allowing(user, :view_issue_description, project_roles)

          # Each role must independently satisfy BOTH tracker access AND issue visibility.
          # This prevents cross-role escalation (tracker from role A + visibility from role B).
          roles.any? do |role|
            tracker_accessible = role.permissions_all_trackers?(:view_issue_description) ||
                                  vid_tracker_allowed?(role, :view_issue_description)
            next false unless tracker_accessible

            role_allows_issue_visibility?(role, user)
          end
        end

        # view_watched_issues opens watched issues only where the user has view_issues too,
        # as the issue page asks it.
        def vid_watching_granted?(user)
          return false unless tracker_permission_granted?(user, :view_watched_issues)
          return true if user.admin?
          return vid_roles_allowing(user, :view_issues).any? unless vid_reading?(user) && !user.authorized_by_oauth?

          RedmineViewIssueDescription::WatchedClauseCache.view_issues_too?(vid_roles_allowing(user, :view_watched_issues))
        end

        def watcher_access_granted?(user)
          return false unless user && user.logged?
          # The set first: few of the issues in a list are watched
          return false if vid_reading?(user) && !RedmineViewIssueDescription::WatchedClauseCache.watched_issue_ids(user).include?(id)
          return false unless vid_watching_granted?(user)
          return true if vid_reading?(user)

          # Direct watcher check
          return true if respond_to?(:watched_by?) && watched_by?(user)

          # Group watcher check via watcher_principals (Users + Groups)
          if respond_to?(:watcher_principals) && user.respond_to?(:is_or_belongs_to?)
            return true if watcher_principals.any? { |principal| user.is_or_belongs_to?(principal) }
          end

          false
        end

        # True when the user may open this issue (its page, its API show and the
        # payload of a Redmine 7 webhook). Same paths as
        # IssuesController#vid_description_access?: admin, explicit
        # view_issue_description grant, assignee, watcher with view_watched_issues.
        def detail_access_granted?(user)
          return false unless user
          return true if user.admin?

          description_access_granted?(user) ||
            vid_assigned_to?(user) ||
            watcher_access_granted?(user)
        end

        # Makes #description return nil on this loaded record only, for lists
        # (issue queries) shown to a user who may not open the issue. The
        # attribute itself is untouched, so a save never writes the nil.
        def vid_hide_description!(hidden = true)
          @vid_description_hidden = hidden
        end

        def vid_description_hidden?
          @vid_description_hidden == true
        end

        # Hides the attachments of this loaded record (their names), for an issue
        # mail to a recipient who may not open the issue. Never saved.
        def vid_hide_attachments!(hidden = true)
          @vid_attachments_hidden = hidden
        end

        def vid_attachments_hidden?
          @vid_attachments_hidden == true
        end

        def attachments
          @vid_attachments_hidden ? Attachment.none : super
        end

        def description
          @vid_description_hidden ? nil : super
        end

        def addable_watcher_users_with_vid(user = User.current)
          base = addable_watcher_users_without_vid(user)
          return base unless project

          # Preload roles per project member to avoid N+1 queries in tracker_permission_granted?
          preloaded_roles = if project.respond_to?(:members)
            scope = project.members
            if scope.respond_to?(:includes)
              scope.includes(:roles).each_with_object({}) { |m, h| h[m.user_id] = m.roles }
            else
              {}
            end
          else
            {}
          end

          # Filter out base candidates that lack view_watched_issues —
          # core addable_watcher_users may include users the role form would
          # otherwise allow to self-watch without the permission.
          # Use non-destructive select to avoid mutating the array returned by core.
          base = base.select do |candidate|
            next true unless candidate.is_a?(User)

            roles = candidate.respond_to?(:id) ? preloaded_roles[candidate.id] : nil
            tracker_permission_granted?(candidate, :view_watched_issues, roles)
          end

          project_candidates = project.respond_to?(:users) ? project.users : []
          return base if project_candidates.empty?

          extra = project_candidates.select do |candidate|
            next false if base.include?(candidate)

            roles = candidate.respond_to?(:id) ? preloaded_roles[candidate.id] : nil
            tracker_permission_granted?(candidate, :view_watched_issues, roles)
          end

          (base + extra).uniq
        end

        def valid_watcher_with_vid?(principal)
          return valid_watcher_without_vid?(principal) unless principal.is_a?(User)

          return false unless principal.logged? && principal.respond_to?(:active?) && principal.active?

          # view_watched_issues is the only gate to become a watcher.
          # Falling through to core would allow any visible user to self-watch,
          # bypassing this permission model (e.g. via the issue edit form).
          tracker_permission_granted?(principal, :view_watched_issues)
        end

        def visible_with_vid?(usr = nil)
          user = usr || User.current
          return true if user&.admin?

          # Core first: asking for the watchers costs a query per issue.
          visible_without_vid?(user) || watcher_access_granted?(user)
        end
      end

      module ClassMethods
        # Ids of the given loaded issues that the user may open (#detail_access_granted?),
        # with what that check reads preloaded in one query each.
        def vid_openable_ids(issues, user)
          return issues.map(&:id) if user.admin?

          associations = [:project, :tracker]
          associations += [:assigned_to, :watcher_users] unless RedmineViewIssueDescription::WatchedClauseCache.reading_for?(user)
          ActiveRecord::Associations::Preloader.new(records: issues, associations: associations).call
          issues.select { |issue| issue.detail_access_granted?(user) }.map(&:id)
        end

        # Issue#detail_access_granted? as a SQL condition, on issues joined with their project,
        # for issues that are not loaded, such as all results of a search.
        def vid_openable_condition(user)
          return '1=1' if user.admin?

          described = Project.allowed_to_condition(user, :view_issue_description) do |role, _|
            visibility =
              case role.issues_visibility.to_s
              when 'all', '' then '1=1'
              when 'default'
                own = " OR #{table_name}.author_id = #{user.id.to_i}" if user.logged?
                "(#{table_name}.is_private = #{connection.quoted_false}#{own})"
              when 'own' then "#{table_name}.author_id = #{user.id.to_i}"
              else '1=0'
              end
            "#{visibility} AND #{vid_tracker_condition(role, :view_issue_description)}"
          end
          conditions = [described, "#{table_name}.assigned_to_id IN (#{[user.id.to_i, *user.group_ids].join(',')})"]
          if user.logged?
            watching = vid_watching_condition(user)
            conditions << "(#{watching} AND #{vid_watched_sql(user)})" unless watching == '1=0'
          end
          "(#{conditions.join(' OR ')})"
        end

        def visible_condition_with_vid(user, options = {})
          base_condition = visible_condition_without_vid(user, options)

          return base_condition unless user&.logged?

          scoped_project_ids = vid_scoped_project_ids(options)
          watched_clauses =
            if defined?(RedmineViewIssueDescription::WatchedClauseCache)
              RedmineViewIssueDescription::WatchedClauseCache.fetch([user.id, scoped_project_ids]) do
                vid_watched_clauses(user, scoped_project_ids)
              end
            else
              vid_watched_clauses(user, scoped_project_ids)
            end
          watched_clauses += vid_non_member_watched_clauses(user, options)
          return base_condition if watched_clauses.empty?

          watched_part = "((#{vid_watched_sql(user)}) AND (#{watched_clauses.join(' OR ')}))"

          "(#{base_condition}) OR (#{watched_part})"
        end

        # user.membership(project), with its roles, its project and the enabled
        # modules of that project loaded for all memberships of the user at once;
        # nil when core has to look (WatchedClauseCache.membership).
        def vid_membership(user, project)
          return unless project && defined?(ActiveRecord::Base) && user.is_a?(ActiveRecord::Base) && user.logged?

          RedmineViewIssueDescription::WatchedClauseCache.membership(user, project)
        end

        # user.allowed_to?(permission, project) with the roles of the user in the
        # project given (from a preloaded membership, see #vid_membership):
        # core's User#membership queries the members table per project. Same rule as
        # core: the project allows the permission (not archived, module enabled),
        # admin, or one of the roles grants it (member roles only on private
        # projects). An OAuth sign-in narrows the roles by its scope, so core decides
        # that case, and the one of an issue without a project.
        def vid_allowed_in_membership?(user, permission, project, roles)
          return user.allowed_to?(permission, project) unless project && user.respond_to?(:authorized_by_oauth?) && !user.authorized_by_oauth?
          return false unless project.allows_to?(permission)
          return true if user.admin?

          roles.any? { |role| (project.is_public? || role.member?) && role.allowed_to?(permission) }
        end

        private

        # Watched by the user, or by a group of the user. Not correlated with the issue:
        # PostgreSQL would estimate a subquery per issue, and compile the query for it.
        # In a request that only reads, the ids themselves: with a subquery PostgreSQL reads
        # and sorts all issues for one page of the list. Not for who watches very many: then
        # the long list of ids takes more than it saves.
        def vid_watched_sql(user)
          if defined?(RedmineViewIssueDescription::WatchedClauseCache) &&
             RedmineViewIssueDescription::WatchedClauseCache.reading_for?(user)
            ids = RedmineViewIssueDescription::WatchedClauseCache.watched_issue_ids(user)
            return '1=0' if ids.empty?
            return "#{Issue.table_name}.id IN (#{ids.join(',')})" if ids.size <= RedmineViewIssueDescription::WatchedClauseCache::NAMED_IDS
          end

          user_id = user.id.to_i
          <<~SQL.gsub(/\s+/, ' ').strip
            #{Issue.table_name}.id IN (
              SELECT w.watchable_id FROM watchers w
              WHERE w.watchable_type = 'Issue'
                AND (
                  w.user_id = #{user_id}
                  OR w.user_id IN (
                    SELECT gu.group_id FROM groups_users gu
                    WHERE gu.user_id = #{user_id}
                  )
                )
            )
          SQL
        end

        def vid_tracker_condition(role, permission)
          return '1=1' if role.permissions_all_trackers?(permission)

          tracker_ids = role.permissions_tracker_ids(permission)
          tracker_ids.any? ? "#{table_name}.tracker_id IN (#{tracker_ids.map(&:to_i).join(',')})" : '1=0'
        end

        # Issue#vid_watching_granted? as a SQL condition.
        def vid_watching_condition(user, options = {})
          watching = Project.allowed_to_condition(user, :view_watched_issues, options) do |role, _|
            vid_tracker_condition(role, :view_watched_issues)
          end
          return watching if watching == '1=0'

          "(#{watching} AND #{Project.allowed_to_condition(user, :view_issues, options)})"
        end

        # The same for the public projects the user is no member of, through the role
        # Non member or the roles a project gives to that group. Not in the memo:
        # core keeps what this reads on the user.
        def vid_non_member_watched_clauses(user, options)
          return [] unless defined?(ActiveRecord::Base) && user.is_a?(ActiveRecord::Base)

          own = user.project_ids
          roles = user.project_ids_by_role.reject { |_, ids| (ids - own).empty? }.keys << user.builtin_role
          return [] if roles.none? { |role| role.allowed_to?(:view_watched_issues) }

          [vid_watching_condition(user, options)]
        end

        # The per-project part of the watched condition: one clause per membership
        # whose roles grant view_issues and view_watched_issues (all trackers, or the listed ones).
        def vid_watched_clauses(user, scoped_project_ids)
          # Tracker ids are read once per call; the result is memoized per request
          # (WatchedClauseCache), not per process, so a new tracker is seen at once.
          tracker_ids = Tracker.respond_to?(:pluck) ? Tracker.pluck(:id) : Tracker.all.map(&:id)
          watched_clauses = []

          # Per project the user is a member of: their roles, when these grant the permission.
          roles_by_project =
            if defined?(ActiveRecord::Base) && user.is_a?(ActiveRecord::Base) && user.class.reflect_on_association(:memberships)
              RedmineViewIssueDescription::WatchedClauseCache.member_watching_roles(user)
            else
              memberships = user.respond_to?(:memberships) ? Array(user.memberships) : []
              memberships.select { |member| vid_allowed_in_membership?(user, :view_watched_issues, member.project, member.roles) }
                         .select { |member| vid_allowed_in_membership?(user, :view_issues, member.project, member.roles) }
                         .to_h { |member| [member.project.id, member.roles] }
            end
          roles_by_project.each do |project_id, roles|
            # The caller's project restriction lives inside base_condition (core keeps it
            # in Project.allowed_to_condition's base_statement), and the watched part is
            # OR'ed outside of it. Re-apply the restriction here or project-scoped callers
            # such as the project activity tab would also see watched issues from every
            # other project the user is a member of.
            next if scoped_project_ids && !scoped_project_ids.include?(project_id)

            # view_watched_issues: only lets the user see issues they are actually watching
            if roles.any? { |role| role.permissions_all_trackers?(:view_watched_issues) }
              watched_clauses << "#{Issue.table_name}.project_id = #{project_id}"
            else
              allowed = tracker_ids.select do |tid|
                roles.any? { |role| role.permissions_tracker_ids?(:view_watched_issues, tid) }
              end
              unless allowed.empty?
                watched_clauses << "(#{Issue.table_name}.project_id = #{project_id} AND #{Issue.table_name}.tracker_id IN (#{allowed.join(',')}))"
              end
            end
          end

          watched_clauses.uniq
        end

        # Project ids the caller restricted the query to, or nil when the caller is
        # unscoped (global / cross-project). Mirrors what core does with
        # options[:project] / options[:with_subprojects] in Project#project_condition:
        # without :with_subprojects only the requested project counts, with it the
        # requested project and its descendants do.
        #
        # Returning nil (and not an id list) for unscoped callers keeps the emitted
        # SQL byte-for-byte identical for them.
        def vid_scoped_project_ids(options)
          return nil unless options.is_a?(Hash)

          project = options[:project]
          return nil unless project

          projects =
            if options[:with_subprojects] && project.respond_to?(:self_and_descendants)
              scope = project.self_and_descendants
              # ActiveRecord::Relation#ids plucks without instantiating the records;
              # anything else (plain arrays in the specs) is walked directly.
              scope.respond_to?(:ids) ? Array(scope.ids) : Array(scope)
            else
              [project]
            end

          # Fails closed: an unusable scope yields [] and drops every watched clause,
          # which is narrower than the caller asked for but never leaks.
          projects.map { |candidate| candidate.respond_to?(:id) ? candidate.id : candidate }.compact.map(&:to_i)
        end
      end
    end
  end
end

Issue.include(RedmineViewIssueDescription::Patches::IssuePatch::InstanceMethods)
# prepend, not alias_method (Jan, 2026-10-07): see PrependChain.
RedmineViewIssueDescription::PrependChain.wrap(Issue, :IssueVisible, :visible?,
                                               with: :visible_with_vid?, without: :visible_without_vid?)
# addable_watcher_users is gone from Redmine 7 core; wrapped only where it exists.
if Issue.method_defined?(:addable_watcher_users)
  RedmineViewIssueDescription::PrependChain.wrap(Issue, :IssueAddableWatcherUsers, :addable_watcher_users,
                                                 with: :addable_watcher_users_with_vid,
                                                 without: :addable_watcher_users_without_vid)
end
if Issue.method_defined?(:valid_watcher?)
  RedmineViewIssueDescription::PrependChain.wrap(Issue, :IssueValidWatcher, :valid_watcher?,
                                                 with: :valid_watcher_with_vid?, without: :valid_watcher_without_vid?)
end

Issue.singleton_class.include(RedmineViewIssueDescription::Patches::IssuePatch::ClassMethods)
if Issue.singleton_class.method_defined?(:visible_condition)
  RedmineViewIssueDescription::PrependChain.wrap(Issue.singleton_class, :IssueVisibleCondition, :visible_condition,
                                                 with: :visible_condition_with_vid,
                                                 without: :visible_condition_without_vid)
end
