# frozen_string_literal: true

require_relative '../test_helper'

# Issue#visible? asks core first and the watchers only when core refuses, and
# reads the memberships of the user once per request. Neither may change who sees
# an issue or who may open it.
class IssueVisibleCostTest < ActiveSupport::TestCase
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :groups_users

  setup do
    @project = create_project
    @user = User.generate!
    @author = User.generate!
  end

  def create_project(attributes = {})
    project = Project.generate!({ is_public: false, enabled_module_names: %w[issue_tracking] }.merge(attributes))
    project.trackers = Tracker.all.to_a
    project
  end

  def join(principal, role, project = @project)
    Member.create!(principal: principal, project: project, roles: [role])
  end

  def create_issue(attributes = {})
    Issue.generate!({ project: @project, author: @author }.merge(attributes))
  end

  # A new request: nothing remembered, neither in the memo nor on the objects.
  def visible?(issue, user = @user)
    RedmineViewIssueDescription::WatchedClauseCache.clear
    Issue.find(issue.id).visible?(User.find(user.id))
  end

  def opens?(issue, user = @user)
    RedmineViewIssueDescription::WatchedClauseCache.clear
    Issue.find(issue.id).detail_access_granted?(User.find(user.id))
  end

  # Whether the issue opens after a change in a request that had already loaded the
  # memberships of the user.
  def opens_after(issue)
    RedmineViewIssueDescription::WatchedClauseCache.clear
    RedmineViewIssueDescription::WatchedClauseCache.memberships_of(@user)
    yield
    Issue.find(issue.id).detail_access_granted?(User.find(@user.id))
  end

  # As in a GET of the user, where the issues they watch and their rights per project are
  # read once.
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

  def queries(pattern, &)
    count = 0
    counter = ->(*, payload) { count += 1 if payload[:name] != 'SCHEMA' && !payload[:cached] && payload[:sql].match?(pattern) }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
    count
  end

  # What core answers for an issue of someone else, public or private, per
  # "Issues visibility" of the role. nil: the user is no member of the project.
  CORE = {
    'all' => { public: true, private: true },
    'default' => { public: true, private: false },
    'own' => { public: false, private: false },
    'no view_issues' => { public: false, private: false },
    nil => { public: false, private: false }
  }.freeze

  CORE.each do |visibility, core|
    [true, false].each do |watched_right|
      [nil, :user, :group].each do |watcher|
        [:public, :private].each do |kind|
          # Without a membership the right to see watched issues has no role to come from,
          # and without view_issues it gives nothing: the issue page refuses too.
          watcher_grants = !watcher.nil? && watched_right && ![nil, 'no view_issues'].include?(visibility)
          expected = core[kind] || watcher_grants

          test "#{kind} issue, issues visibility #{visibility.inspect}, view_watched_issues #{watched_right}, " \
               "watched by #{watcher.inspect}: #{expected ? 'visible' : 'hidden'}" do
            permissions = []
            permissions << :view_issues unless visibility == 'no view_issues'
            permissions << :view_watched_issues if watched_right
            role = Role.generate!(permissions: permissions, issues_visibility: core_visibility(visibility))
            join(@user, role) if visibility
            issue = create_issue(is_private: kind == :private)
            watch(issue, watcher)

            assert_equal core[kind], Issue.find(issue.id).visible_without_vid?(User.find(@user.id)), 'core itself'
            assert_equal expected, visible?(issue)
            other = create_issue
            user = User.find(@user.id)
            reading(user) do
              assert_equal [expected, core[:public]], [issue, other].map { |one| Issue.find(one.id).visible?(user) }, 'in a GET'
              assert_equal watcher_grants, Issue.find(issue.id).detail_access_granted?(user), 'opens in a GET'
              assert_not Issue.find(other.id).detail_access_granted?(user), 'opens another issue in a GET'
              assert_equal opens?(issue), watcher_grants
            end
            assert_equal expected, Issue.visible(User.find(@user.id)).exists?(issue.id), 'the scope agrees'
          end
        end
      end
    end
  end

  def core_visibility(visibility)
    %w[all default own].include?(visibility) ? visibility : 'all'
  end

  def watch(issue, watcher)
    case watcher
    when :user
      Watcher.insert_all([{ watchable_type: 'Issue', watchable_id: issue.id, user_id: @user.id }])
    when :group
      group = Group.generate!
      group.users << @user
      Watcher.insert_all([{ watchable_type: 'Issue', watchable_id: issue.id, user_id: group.id }])
    end
  end

  test 'a non member who watches an issue of a public project needs the right on the Non member role' do
    @project = create_project(is_public: true)
    Role.non_member.update!(permissions: [:view_issues], issues_visibility: 'own')
    issue = create_issue
    watch(issue, :user)
    assert_not visible?(issue)
    assert_not opens?(issue)

    vid_grant(Role.non_member, :view_watched_issues)
    assert visible?(issue)
    assert opens?(issue)
  end

  test 'the own issues of a role that sees only its own are visible, those of others are not' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_issue_description], issues_visibility: 'own'))
    own = create_issue(author: @user, is_private: true)
    other = create_issue

    assert visible?(own)
    assert opens?(own)
    assert_not visible?(other)
    assert_not opens?(other)
  end

  test 'a user without view_issue_description sees the issue but does not open it' do
    join(@user, Role.generate!(permissions: [:view_issues]))
    issue = create_issue
    assert visible?(issue)
    assert_not opens?(issue)
  end

  test 'a role on one project gives nothing on another project' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_issue_description, :view_watched_issues]))
    elsewhere = create_project
    join(@user, Role.generate!(permissions: []), elsewhere)
    here = create_issue
    there = create_issue(project: elsewhere)
    watch(there, :user)

    user = User.find(@user.id)
    RedmineViewIssueDescription::WatchedClauseCache.memberships_of(user)
    assert here.detail_access_granted?(user)
    assert_not there.detail_access_granted?(user)
    assert_not there.visible?(user)
  end

  test 'the project decides too: a module switched off or an archived project opens nothing' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_issue_description, :view_watched_issues]))
    issue = create_issue
    watch(issue, :user)
    assert opens?(issue)

    assert_not opens_after(issue) { @project.disable_module!(:issue_tracking) }
    assert_not Issue.find(issue.id).visible?(User.find(@user.id))
    assert opens_after(issue) { @project.reload.enabled_module_names = %w[issue_tracking news] }
    assert_not opens_after(issue) { @project.enabled_module_names = %w[news] }
    assert opens_after(issue) { @project.enabled_module_names = %w[issue_tracking] }
    assert_not opens_after(issue) { @project.reload.archive }
    assert_not Issue.find(issue.id).visible?(User.find(@user.id))
  end

  test 'one user never gets the memberships of another user in the same request' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_issue_description]))
    issue = create_issue
    stranger = User.generate!
    [@user, stranger].each { |user| RedmineViewIssueDescription::WatchedClauseCache.memberships_of(user) }

    assert issue.detail_access_granted?(@user)
    assert_not issue.detail_access_granted?(stranger)
    assert_not issue.detail_access_granted?(User.anonymous)
    assert issue.detail_access_granted?(@user)
  end

  test 'a membership or a right taken away in the same request counts at once' do
    role = Role.generate!(permissions: [:view_issues, :view_issue_description])
    issue = create_issue
    member = nil

    assert_not opens?(issue)
    assert opens_after(issue) { member = join(@user, role) }
    assert_not opens_after(issue) { role.remove_permission!(:view_issue_description) }
    assert opens_after(issue) { role.add_permission!(:view_issue_description) }
    assert_not opens_after(issue) { member.destroy }
  end

  test 'the watchers are not read for an issue core already shows' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_watched_issues]))
    issue = Issue.find(create_issue.id)
    assert_equal 0, queries(/watchers/) { assert issue.visible?(User.find(@user.id)) }
  end

  test 'the lookups for opening issues do not grow with the number of projects' do
    role = Role.generate!(permissions: [:view_issues, :view_issue_description])
    issues = Array.new(6) do
      project = create_project
      join(@user, role, project)
      create_issue(project: project)
    end

    %w[members roles enabled_modules].each do |table|
      three, six = [issues.first(3), issues].map do |list|
        RedmineViewIssueDescription::WatchedClauseCache.clear
        user = User.find(@user.id)
        queries(/FROM .#{table}\b/) { list.each { |issue| assert Issue.find(issue.id).detail_access_granted?(user) } }
      end
      assert_equal three, six, table
    end
  end

  test 'a list in a GET costs the same queries for two issues as for twelve' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_watched_issues], issues_visibility: 'own'))
    group = Group.generate!
    group.users << @user
    issues = Array.new(12) do |index|
      create_issue.tap do |issue|
        issue.update_columns(assigned_to_id: (index.even? ? @author : group).id)
        watch(issue, :user)
      end
    end

    [issues.first(2), issues].each do |list|
      user = User.find(@user.id)
      reading(user) do
        records = Issue.where(id: list).preload(:project, :tracker).to_a
        assert_equal 1, queries(/FROM .watchers/) { assert(records.all? { |issue| issue.visible?(user) }) }
        # The projects whose issues the user may open
        assert_equal 1, queries(/./) { assert(records.all? { |issue| issue.detail_access_granted?(user) }) }
      end
    end
  end

  test 'in a GET the assignee opens the issue, also through a group, and nobody else' do
    join(@user, Role.generate!(permissions: [:view_issues]))
    group = Group.generate!
    group.users << @user
    join(group, Role.generate!(permissions: [:view_issues]))
    mine, ours, theirs = [@user, group, @author].map do |assignee|
      create_issue.tap { |issue| issue.update_columns(assigned_to_id: assignee.id) }
    end
    nobody = create_issue

    user = User.find(@user.id)
    reading(user) do
      assert_equal [true, true, false, false],
                   [mine, ours, theirs, nobody].map { |issue| Issue.find(issue.id).detail_access_granted?(user) }
      stranger = User.generate!
      assert_equal [false] * 4, [mine, ours, theirs, nobody].map { |issue| Issue.find(issue.id).detail_access_granted?(stranger) }
      assert_equal [false] * 4, [mine, ours, theirs, nobody].map { |issue| Issue.find(issue.id).detail_access_granted?(User.anonymous) }
    end
  end

  test 'deciding in SQL, or in a GET, gives the issues that open one by one, for every kind of user' do
    public_project = create_project(is_public: true)
    group = Group.generate!
    group.users << @user
    first, second = Tracker.order(:id).first(2)
    own = Role.generate!(permissions: [:view_issues, :view_issue_description], issues_visibility: 'own')
    default = Role.generate!(permissions: [:view_issues, :view_issue_description, :view_watched_issues], issues_visibility: 'default')
    default.set_permission_trackers(:view_issue_description, [first.id])
    default.set_permission_trackers(:view_watched_issues, [second.id])
    default.save!
    Member.create!(principal: @user, project: @project, roles: [own, default])
    Role.non_member.update!(permissions: [:view_issues, :view_watched_issues])
    Role.anonymous.update!(permissions: [:view_issues, :view_issue_description], issues_visibility: 'default')

    # What a real installation has too: a closed and an archived project, one without
    # the module, and a public one with rights for the Non member group.
    others = Array.new(3) { create_project.tap { |project| Member.create!(principal: @user, project: project, roles: [default]) } }
    for_all = create_project(is_public: true)
    Member.create!(principal: Group.non_member, project: for_all, roles: [Role.generate!(permissions: [:view_issues, :view_issue_description])])

    issues = [@project, public_project, create_project, for_all, *others].product([first, second], [true, false], [@user, @author]).flat_map do |project, tracker, is_private, author|
      Array.new(4) do |index|
        create_issue(project: project, tracker: tracker, is_private: is_private, author: author).tap do |issue|
          issue.update_columns(assigned_to_id: [nil, @author.id, group.id, nil][index])
          watch(issue, index == 3 ? :user : nil)
        end
      end
    end

    others[0].close
    others[1].archive
    others[2].disable_module!(:issue_tracking)

    counts = [@user, @author, User.generate!, User.anonymous, User.find(1)].map do |someone|
      user = User.find(someone.id)
      RedmineViewIssueDescription::WatchedClauseCache.clear
      one_by_one = Issue.where(id: issues).select { |issue| issue.detail_access_granted?(user) }.map(&:id).sort
      in_a_get = reading(user) { Issue.where(id: issues).select { |issue| issue.detail_access_granted?(user) }.map(&:id).sort }
      in_sql = Issue.joins(:project).where(id: issues).where(Issue.vid_openable_condition(user)).pluck(:id).sort
      assert_equal one_by_one, in_a_get, user.login
      assert_equal one_by_one, in_sql, user.login
      one_by_one.size
    end
    # The same numbers as before the rights were read once or decided in SQL, and the private
    # issues of their own that the first two see with issues visibility "default": 9 and 6
    assert_equal [115 + 9, 80 + 6, 16, 32, 224], counts
  end

  # A role with view_issue_description opens exactly what its "Issues visibility" lets
  # core show: the private issues of the author and the assignee with them.
  %w[all default own].each do |visibility|
    test "with view_issue_description and issues visibility #{visibility} the user opens what core shows them" do
      role = Role.generate!(permissions: [:view_issues, :view_issue_description, :view_watched_issues], issues_visibility: visibility)
      join(@user, role)
      group = Group.generate!
      group.users << @user
      issues = [true, false].flat_map do |is_private|
        [[@user, nil], [@author, @user.id], [@author, group.id], [@author, nil]].map do |author, assignee_id|
          create_issue(is_private: is_private, author: author).tap { |issue| issue.update_columns(assigned_to_id: assignee_id) }
        end
      end
      # First the four private ones: of the user, assigned to them, to their group, and neither
      expected = issues.values_at(*{ 'all' => 0..7, 'default' => [0, 1, 2, 4, 5, 6, 7], 'own' => [0, 1, 2, 4, 5, 6] }[visibility])
      assert_equal expected.map(&:id), issues.select { |issue| Issue.find(issue.id).visible_without_vid?(User.find(@user.id)) }.map(&:id), 'core itself'
      assert_opened expected, issues, User.find(@user.id)

      role.remove_permission!(:view_issue_description)
      assert_opened issues.values_at(1, 2, 5, 6), issues, User.find(@user.id)
    end
  end

  test 'the author opens a private issue only on a tracker of the role that lets them see it' do
    first, second = Tracker.order(:id).first(2)
    role = Role.generate!(permissions: [:view_issues, :view_issue_description], issues_visibility: 'default')
    role.set_permission_trackers(:view_issue_description, [first.id])
    role.save!
    join(@user, role)
    issues = [first, second].map { |tracker| create_issue(tracker: tracker, is_private: true, author: @user) }
    assert_opened issues.first(1), issues, User.find(@user.id)
  end

  test 'a private issue of Anonymous opens for nobody who is not logged in' do
    @project.update!(is_public: true)
    Role.anonymous.update!(permissions: [:view_issues, :view_issue_description], issues_visibility: 'default')
    issues = [true, false].map { |is_private| create_issue(is_private: is_private, author: User.anonymous) }
    assert_opened issues.last(1), issues, User.anonymous
  end

  # One by one, in a GET and in SQL, with the watched issues by id and, above NAMED_IDS, by subquery
  def assert_opened(expected, issues, user)
    cache = RedmineViewIssueDescription::WatchedClauseCache
    ids = expected.map(&:id).sort
    Watcher.where(watchable: issues).delete_all # Redmine lets the author watch a new issue
    cache.clear
    assert_equal ids, Issue.where(id: issues).select { |issue| issue.detail_access_granted?(user) }.map(&:id).sort, 'one by one'
    watch(create_issue, :user)
    [cache::NAMED_IDS, 0].each do |named|
      stub_const(cache, :NAMED_IDS, named) do
        reading(user) do
          assert_equal ids, Issue.where(id: issues).select { |issue| issue.detail_access_granted?(user) }.map(&:id).sort, "in a GET, #{named}"
          assert_equal ids, Issue.joins(:project).where(id: issues).where(Issue.vid_openable_condition(user)).pluck(:id).sort, "in SQL, #{named}"
          assert_equal ids, Issue.visible(user).where(id: ids).pluck(:id).sort, "the scope, #{named}"
        end
      end
    end
  end

  test 'asking about another user in a GET reads only their rights in the project, and keeps nothing' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_issue_description, :view_watched_issues]))
    3.times { join(@author, Role.generate!(permissions: [:view_issues]), create_project) }
    watcher = Role.generate!(permissions: [:view_issues, :view_watched_issues], issues_visibility: 'own')
    join(@author, watcher)
    issue = create_issue(author: @user)
    Watcher.create!(watchable: issue, user: @author)

    reading(User.find(@user.id)) do
      assert Issue.find(issue.id).visible?
      other = User.find(@author.id)
      all_projects = queries(/SELECT .projects.\..id. FROM .projects. WHERE/) { assert Issue.find(issue.id).visible?(other) }
      assert_equal 0, all_projects
      Watcher.where(watchable: issue).delete_all
      assert_not Issue.find(issue.id).visible?(other)
    end
  end

  test 'an OAuth sign-in opens only what its scope allows, one by one and in SQL' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_issue_description, :view_watched_issues]))
    described = create_issue
    watched = create_issue
    watch(watched, :user)
    ids = [described.id, watched.id]

    { [:view_issues, :view_issue_description] => ids, [:view_issues] => [], [:view_watched_issues] => [],
      [:view_issues, :view_watched_issues] => [watched.id] }.each do |scope, open_ids|
      user = User.find(@user.id)
      user.oauth_scope = scope
      reading(user) do
        assert_equal open_ids, Issue.where(id: ids).order(:id).select { |issue| issue.detail_access_granted?(user) }.map(&:id)
        assert_equal open_ids, Issue.joins(:project).where(id: ids).where(Issue.vid_openable_condition(user)).order(:id).pluck(:id)
      end
    end
  end

  test 'asking for view_issues too costs no query of its own in a GET' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_watched_issues], issues_visibility: 'own'))
    issue = create_issue
    watch(issue, :user)
    user = User.find(@user.id)

    reading(user) do
      projects = queries(/SELECT .projects.\..id. FROM .projects. WHERE/) do
        assert_includes Issue.visible_condition(user), "project_id = #{@project.id}"
        assert Issue.find(issue.id).visible?(user)
      end
      assert_equal 1, projects
    end
  end

  test 'outside a GET a removed watcher loses the issue at once' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_watched_issues], issues_visibility: 'own'))
    issue = create_issue
    watch(issue, :user)
    user = User.find(@user.id)
    assert Issue.find(issue.id).visible?(user)
    Issue.find(issue.id).remove_watcher(@user)
    assert_not Issue.find(issue.id).visible?(user)
    assert_not Issue.find(issue.id).detail_access_granted?(user)
  end

  test 'asking many users about one project loads only their membership in it' do
    role = Role.generate!(permissions: [:view_issues, :view_issue_description])
    3.times { join(@user, role, create_project) }
    join(@user, role)
    issue = create_issue
    RedmineViewIssueDescription::WatchedClauseCache.clear
    assert issue.detail_access_granted?(User.find(@user.id))
    assert_nil RedmineViewIssueDescription::WatchedClauseCache.memberships&.dig(@user.id)
  end

  test 'the author is not loaded for the issue of someone else' do
    join(@user, Role.generate!(permissions: [:view_issues, :view_issue_description], issues_visibility: 'own'))
    issue = Issue.find(create_issue.id)
    assert_not issue.detail_access_granted?(User.find(@user.id))
    assert_not issue.association(:author).loaded?
  end
end
