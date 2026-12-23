# frozen_string_literal: true

require_relative '../test_helper'

# The assignee may always open an issue. Without this check a member with
# edit_issues could assign an issue they may not open to themselves through
# the context menu or bulk edit (POST /issues/bulk_update), the one edit path
# the plugin did not refuse, and then read its description (decision q3 of
# 2026-10-07). The same goes for a tracker, project or private flag with which
# the user may open the issue, and for a copy. Other bulk changes and assigning
# someone else stay as core has them.
class IssueBulkAssignTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows,
           :groups_users

  setup do
    @project = Project.find('ecookbook')
    @dlopper = User.find_by_login('dlopper') # Developer: edit_issues, no view_issue_description
    @role = Role.find_by_name('Developer')
    @issue = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1),
                             description: 'Vidbulk secret description')
    log_user('dlopper', 'foo')
  end

  test 'assigning an issue the user may not open to themselves is refused' do
    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { assigned_to_id: @dlopper.id } }
    assert_response :forbidden
    assert_nil @issue.reload.assigned_to_id

    get "/issues/#{@issue.id}"
    assert_response :forbidden
  end

  test '"me" is refused the same way and assigns nothing' do
    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { assigned_to_id: 'me' } }
    assert_response :forbidden
    assert_nil @issue.reload.assigned_to_id
  end

  test 'a group the user belongs to counts as themselves' do
    group = Group.find(10)
    group.users << @dlopper unless group.users.include?(@dlopper)
    Member.create!(principal: group, project: @project, roles: [Role.find_by_name('Developer')])
    with_settings issue_group_assignment: '1' do
      post '/issues/bulk_update', params: { ids: [@issue.id], issue: { assigned_to_id: group.id } }
    end
    assert_response :forbidden
    assert_nil @issue.reload.assigned_to_id
  end

  test 'copying with self-assignment is refused too' do
    assert_no_difference 'Issue.count' do
      post '/issues/bulk_update', params: { ids: [@issue.id], copy: '1', issue: { project_id: @project.id, assigned_to_id: @dlopper.id } }
    end
    assert_response :forbidden
  end

  test 'assigning someone else stays as core has it' do
    jsmith = User.find_by_login('jsmith')
    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { assigned_to_id: jsmith.id } }
    assert_response :redirect
    assert_equal jsmith.id, @issue.reload.assigned_to_id
  end

  test 'other bulk changes stay as core has them' do
    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { priority_id: 6 } }
    assert_response :redirect
    assert_equal 6, @issue.reload.priority_id
  end

  test 'only a tracker on which the user may open issues is refused for one they may not open' do
    open_on(2)
    other = Issue.generate!(project: @project, tracker: Tracker.find(2), author: User.find(1))

    post '/issues/bulk_update', params: { ids: [other.id, @issue.id], issue: { tracker_id: 2 } }
    assert_response :forbidden
    assert_equal 1, @issue.reload.tracker_id

    get "/issues/#{@issue.id}"
    assert_response :forbidden

    # a tracker that opens nothing stays as core has it
    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { tracker_id: 3 } }
    assert_response :redirect
    assert_equal 3, @issue.reload.tracker_id

    @issue.update_columns(tracker_id: 2)
    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { tracker_id: 1 } }
    assert_response :redirect
    assert_equal 1, @issue.reload.tracker_id
  end

  test 'copying an issue the user may not open is refused, as its copy form is' do
    assert_no_difference 'Issue.count' do
      post '/issues/bulk_update', params: { ids: [@issue.id], copy: '1', issue: { project_id: @project.id } }
    end
    assert_response :forbidden

    vid_grant(@role, :view_issue_description)
    assert_difference 'Issue.count' do
      post '/issues/bulk_update', params: { ids: [@issue.id], copy: '1', issue: { project_id: @project.id } }
    end
  end

  test 'a project in which the user may open issues is refused' do
    project = Project.find(2)
    role = Role.generate!(permissions: [:view_issues, :add_issues, :edit_issues, :view_issue_description])
    Member.where(project_id: project.id, user_id: @dlopper.id).destroy_all
    Member.create!(principal: @dlopper, project: project, roles: [role])

    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { project_id: project.id } }
    assert_response :forbidden
    assert_equal @project.id, @issue.reload.project_id
  end

  test 'making a private issue public is refused when that opens it' do
    role = Role.generate!(issues_visibility: 'default', permissions: [:view_issues, :view_issue_description])
    Member.find_by(project_id: @project.id, user_id: @dlopper.id).roles << role
    @role.update!(issues_visibility: 'all')
    vid_grant(@role, :set_issues_private)
    @issue.update_columns(is_private: true)

    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { is_private: '0' } }
    assert_response :forbidden
    assert @issue.reload.is_private?
  end

  # view_issue_description on one tracker only
  def open_on(tracker_id)
    vid_grant(@role, :view_issue_description)
    @role.set_permission_trackers(:view_issue_description, [tracker_id])
    @role.save!
  end

  test 'with view_issue_description the user may assign themselves' do
    vid_grant(@role, :view_issue_description)

    post '/issues/bulk_update', params: { ids: [@issue.id], issue: { assigned_to_id: @dlopper.id } }
    assert_response :redirect
    assert_equal @dlopper.id, @issue.reload.assigned_to_id
  end
end
