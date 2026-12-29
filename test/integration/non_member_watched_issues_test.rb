# frozen_string_literal: true

require_relative '../test_helper'

# A watcher who is no member of a public project and gets view_watched_issues from the
# role Non member finds in lists, search and files the issues whose page they may open,
# and no other issue.
class NonMemberWatchedIssuesTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :attachments, :workflows

  setup do
    set_tmp_attachments_directory
    vid_grant(Role.non_member, :view_issues, :view_watched_issues)
    @watcher = User.generate!(password: 'non-member', password_confirmation: 'non-member')
    @other = User.generate!(password: 'non-member', password_confirmation: 'non-member')
    @project = public_project
    @issue = private_issue(@project)
    @unwatched = private_issue(@project)
    watch(@issue)
  end

  def public_project(**attributes)
    Project.generate!(enabled_module_names: %w[issue_tracking], is_public: true, trackers: Tracker.all.to_a, **attributes)
  end

  def private_issue(project, **attributes)
    issue = Issue.generate!(project: project, author_id: 1, tracker_id: 1, is_private: true,
                            subject: "Zeppelin #{SecureRandom.hex(4)}", **attributes)
    Attachment.create!(container: issue, file: mock_file(filename: "zeppelin-#{issue.id}.txt"), author_id: 1)
    issue
  end

  def watch(issue, principal = @watcher)
    Watcher.insert!({ watchable_type: 'Issue', watchable_id: issue.id, user_id: principal.id })
  end

  # The issues, by the links on the page
  def listed(path)
    get path
    assert_response :success
    [@issue, @unwatched].select { |issue| response.body.match?(%r{href="/issues/#{issue.id}[^0-9]}) }
  end

  # The issues whose page the user may open, which is what a list may show
  def openable(user)
    Issue.all.select { |issue| issue.visible?(user) && user.allowed_to?(:view_issues, issue.project) }.map(&:id).sort
  end

  def in_lists(user, options = {})
    Issue.joins(:project).where(Issue.visible_condition(User.find(user.id), options)).ids.sort
  end

  test 'the watcher finds the issue in lists, search and files' do
    log_user(@watcher.login, 'non-member')
    get "/issues/#{@issue.id}"
    assert_response :success

    ['/issues?set_filter=1', "/projects/#{@project.identifier}/issues?set_filter=1",
     '/search?q=zeppelin&scope=all&issues=1', '/search?q=zeppelin&scope=all&issues=1&attachments=only'].each do |path|
      assert_equal [@issue], listed(path), path
    end
  end

  test 'who does not watch the issue finds it nowhere' do
    log_user(@other.login, 'non-member')
    get "/issues/#{@issue.id}"
    assert_response :forbidden

    ['/issues?set_filter=1', "/projects/#{@project.identifier}/issues?set_filter=1",
     '/search?q=zeppelin&scope=all&issues=1', '/search?q=zeppelin&scope=all&issues=1&attachments=only'].each do |path|
      assert_empty listed(path), path
    end
  end

  test 'without view_watched_issues for Non member the condition is the one of Redmine' do
    Role.non_member.remove_permission!(:view_watched_issues)
    user = User.find(@watcher.id)

    assert_equal Issue.visible_condition_without_vid(user), Issue.visible_condition(user)
    assert_not_includes in_lists(@watcher), @issue.id
  end

  test 'without view_issues for Non member the page is refused and no list shows the issue' do
    Role.non_member.remove_permission!(:view_issues)
    assert_not_includes in_lists(@watcher), @issue.id

    log_user(@watcher.login, 'non-member')
    get "/issues/#{@issue.id}"
    assert_response :forbidden
  end

  test 'the anonymous user gets the condition of Redmine' do
    vid_grant(Role.anonymous, :view_issues, :view_watched_issues)
    assert_equal Issue.visible_condition_without_vid(User.anonymous), Issue.visible_condition(User.anonymous)
  end

  test 'lists show what the page allows, whatever the project and the tracker' do
    group = Group.generate!
    group.users << @watcher
    watched = {
      private_project: private_issue(public_project(is_public: false)),
      no_module: private_issue(public_project).tap { |i| i.project.enabled_module_names = [] },
      closed: private_issue(public_project).tap { |i| i.project.close },
      archived: private_issue(public_project).tap { |i| i.project.archive },
      other_tracker: private_issue(@project, tracker_id: 2)
    }
    watched.each_value { |issue| watch(issue) }
    by_group = private_issue(@project)
    watch(by_group, group)
    role = Role.non_member
    role.set_permission_trackers(:view_watched_issues, [1])
    role.save!

    assert_equal openable(@watcher), in_lists(@watcher)
    shown = watched.select { |_, issue| in_lists(@watcher).include?(issue.id) }.keys
    assert_equal [:closed], shown
    assert_includes in_lists(@watcher), by_group.id
  end

  test 'the roles a project gives to the group of non members count instead of the role' do
    allowed = Role.generate!(permissions: [:view_issues, :view_watched_issues], issues_visibility: 'own')
    refused = Role.generate!(permissions: [:view_issues], issues_visibility: 'own')
    shown = private_issue(public_project)
    hidden = private_issue(public_project)
    Member.create!(principal: Group.non_member, project: shown.project, roles: [allowed])
    Member.create!(principal: Group.non_member, project: hidden.project, roles: [refused])
    [shown, hidden].each { |issue| watch(issue) }

    assert_includes in_lists(@watcher), shown.id
    assert_not_includes in_lists(@watcher), hidden.id
    assert_equal openable(@watcher), in_lists(@watcher)

    Role.non_member.remove_permission!(:view_watched_issues)
    assert_includes in_lists(@watcher), shown.id
    assert_not_includes in_lists(@watcher), @issue.id
  end

  test 'a member without view_watched_issues does not get it from Non member' do
    Member.create!(principal: @watcher, project: @project, roles: [Role.generate!(permissions: [:view_issues], issues_visibility: 'own')])

    assert_not_includes in_lists(@watcher), @issue.id
    assert_equal openable(@watcher), in_lists(@watcher)
  end

  test 'a list of one project shows only the watched issues of that project' do
    child = private_issue(public_project(parent: @project))
    elsewhere = private_issue(public_project)
    [child, elsewhere].each { |issue| watch(issue) }
    @project.reload # its bounds changed with the child

    assert_equal [@issue.id], in_lists(@watcher, project: @project)
    assert_equal [@issue.id, child.id], in_lists(@watcher, project: @project, with_subprojects: true)
    assert_empty in_lists(@watcher, project: @project, member: true)
  end
end
