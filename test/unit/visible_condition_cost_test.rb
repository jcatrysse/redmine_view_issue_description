# frozen_string_literal: true

require_relative '../test_helper'

# Issue.visible_condition is called several times per page (issue list, gantt,
# my page, search, activity). The plugin's watched-issues part must not cost
# queries per membership of the user, and repeats within a request are free.
class VisibleConditionCostTest < ActiveSupport::TestCase
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers

  setup do
    @role = Role.generate!(permissions: %i[view_issues view_watched_issues])
    @user = User.generate!
  end

  def add_memberships(count)
    count.times do |n|
      project = Project.generate!(enabled_module_names: %w[issue_tracking])
      project.trackers = Tracker.all.to_a
      Member.create!(principal: @user, project: project, roles: [@role])
    end
  end

  def queries_for(user)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { yield user }
    count
  end

  def fresh_user
    RedmineViewIssueDescription::WatchedClauseCache.clear if defined?(RedmineViewIssueDescription::WatchedClauseCache)
    User.find(@user.id)
  end

  test 'the cost does not grow with the number of memberships' do
    add_memberships(5)
    with_5 = queries_for(fresh_user) { |u| Issue.visible_condition(u) }
    add_memberships(5)
    with_10 = queries_for(fresh_user) { |u| Issue.visible_condition(u) }

    assert_equal with_5, with_10, "5 memberships: #{with_5} queries, 10 memberships: #{with_10}"
  end

  test 'a second call in the same request adds no query to core own' do
    add_memberships(3)
    user = fresh_user
    Issue.visible_condition(user)
    core_only = queries_for(user) { |u| Issue.visible_condition_without_vid(u) }
    assert_equal core_only, queries_for(user) { |u| Issue.visible_condition(u) }
  end

  test 'the condition still follows a role change in the same request' do
    project = Project.generate!(enabled_module_names: %w[issue_tracking])
    project.trackers = Tracker.all.to_a
    plain = Role.generate!(permissions: %i[view_issues])
    Member.create!(principal: @user, project: project, roles: [plain])
    user = fresh_user
    assert_not_includes Issue.visible_condition(user), "project_id = #{project.id}"

    plain.add_permission!(:view_watched_issues)
    assert_includes Issue.visible_condition(User.find(@user.id)), "project_id = #{project.id}"
  end

  test 'the condition is the same with and without the cache' do
    add_memberships(3)
    first = Issue.visible_condition(fresh_user)
    cached = Issue.visible_condition(User.find(@user.id))
    assert_equal first, cached
    assert_includes first, 'watchers'
  end

  # As in a GET of the user, see IssueVisibleCostTest.
  def reading(user)
    RedmineViewIssueDescription::WatchedClauseCache.clear
    RedmineViewIssueDescription::WatchedClauseCache.reading = true
    User.current = user
    yield
  ensure
    User.current = nil
    RedmineViewIssueDescription::WatchedClauseCache.clear
    RedmineViewIssueDescription::WatchedClauseCache.reading = nil
  end

  test 'a request that only reads names the watched issues, and finds the same issues' do
    add_memberships(1)
    project = @user.memberships.first.project
    @role.update!(issues_visibility: 'own')
    group = Group.generate!
    group.users << @user
    watched = Issue.generate!(project: project)
    by_group = Issue.generate!(project: project)
    other = Issue.generate!(project: project)
    Watcher.create!(watchable: watched, user: @user)
    Watcher.create!(watchable: by_group, user: group)
    someone = User.generate!
    Member.create!(principal: someone, project: project, roles: [@role])
    asked = User.find(@user.id)
    found = Issue.joins(:project).where(Issue.visible_condition(asked)).order(:id).pluck(:id)

    reading(User.find(@user.id)) do
      condition = Issue.visible_condition(User.current)
      assert_not_includes condition, 'watchers'
      assert_equal found, Issue.joins(:project).where(condition).order(:id).pluck(:id)
      assert_includes found, watched.id
      assert_includes found, by_group.id
      assert_not_includes found, other.id
      assert_includes Issue.visible_condition(someone), 'watchers', 'the subquery for anyone but the user who asks'
    end
  end

  test 'past the limit a request that only reads looks the watched issues up, and finds the same issues' do
    add_memberships(1)
    project = @user.memberships.first.project
    @role.update!(issues_visibility: 'own')
    group = Group.generate!
    group.users << @user
    issues = Array.new(3) { Issue.generate!(project: project) }
    issues.first(2).each { |issue| Watcher.create!(watchable: issue, user: @user) }
    # watched twice, by the user and by the group: one issue
    Watcher.create!(watchable: issues.first, user: group)

    stub_const(RedmineViewIssueDescription::WatchedClauseCache, :NAMED_IDS, 2) do
      reading(User.find(@user.id)) do
        condition = Issue.visible_condition(User.current)
        assert_not_includes condition, 'watchers', 'two issues, at the limit'
        assert_equal issues.first(2).map(&:id), watched_in(project, condition)
      end

      Watcher.create!(watchable: issues.last, user: group)
      reading(User.find(@user.id)) do
        condition = Issue.visible_condition(User.current)
        assert_includes condition, 'watchers', 'the third through the group, past the limit'
        assert_equal issues.map(&:id), watched_in(project, condition)
      end
    end
  end

  def watched_in(project, condition)
    Issue.joins(:project).where(project_id: project.id).where(condition).order(:id).pluck(:id)
  end

  test 'a request that only reads finds nothing through watching for who watches nothing' do
    add_memberships(1)
    @role.update!(issues_visibility: 'own')
    project = @user.memberships.first.project
    Issue.generate!(project: project)
    reading(User.find(@user.id)) do
      condition = Issue.visible_condition(User.current)
      assert_not_includes condition, 'watchers'
      assert_empty Issue.joins(:project).where(project_id: project.id).where(condition).to_a
    end
  end

  test 'a role given through a group counts, also when the group is joined in the same request' do
    project = Project.generate!(enabled_module_names: %w[issue_tracking])
    project.trackers = Tracker.all.to_a
    group = Group.generate!
    Member.create!(principal: group, project: project, roles: [@role])
    assert_not_includes Issue.visible_condition(fresh_user), "project_id = #{project.id}"

    group.users << @user # core adds an inherited membership for the user
    assert_includes Issue.visible_condition(User.find(@user.id)), "project_id = #{project.id}"
  end
end
