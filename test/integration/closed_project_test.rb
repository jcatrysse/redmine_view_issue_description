# frozen_string_literal: true

require_relative '../test_helper'

# A closed project is read-only: what the plugin lets a user read stays
# readable there, and every change is refused, also for an administrator.
class ClosedProjectTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

  setup do
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    vid_grant(@role, :view_issues, :edit_issues, :add_issue_notes)
    @issue = Issue.generate!(project_id: 1, tracker_id: 1, author_id: 1,
                             subject: 'Vidclosed issue', description: 'Vidclosed description')
    Project.find(1).close
    log_user('dlopper', 'foo')
  end

  def assert_changes_refused
    assert_no_difference 'Journal.count' do
      get "/issues/#{@issue.id}/edit"
      assert_response :forbidden
      patch "/issues/#{@issue.id}", params: { issue: { description: 'Vidclosed changed' } }
      assert_response :forbidden
      post '/issues/bulk_update', params: { ids: [@issue.id], issue: { assigned_to_id: 'me' } }
      assert_response :forbidden
    end
    assert_equal 'Vidclosed description', @issue.reload.description
  end

  test 'view_issue_description opens an issue and changes nothing' do
    get "/issues/#{@issue.id}"
    assert_response :forbidden

    vid_grant(@role, :view_issue_description)
    get "/issues/#{@issue.id}"
    assert_response :success
    assert_select 'div.description', text: /Vidclosed description/
    assert_select '#content a.icon-edit', count: 0
    assert_changes_refused

    reset!
    log_user('admin', 'admin')
    assert_changes_refused
  end

  test 'a watcher with view_watched_issues opens the issue and changes nothing' do
    Watcher.create!(watchable: @issue, user: @dlopper)
    get "/issues/#{@issue.id}"
    assert_response :forbidden

    vid_grant(@role, :view_watched_issues)
    get "/issues/#{@issue.id}"
    assert_response :success
    assert_changes_refused
  end

  test 'view_activities shows the activity tab and page' do
    get '/projects/ecookbook/activity'
    assert_response :forbidden

    vid_grant(@role, :view_activities)
    get '/projects/ecookbook/activity'
    assert_response :success
    assert_select '#main-menu a.activity'
  end

  test 'the description column of the issue lists stays, in the project and across projects' do
    @dlopper.memberships.where.not(project_id: 1).destroy_all
    vid_grant(@role, :view_issue_description)
    ['/projects/ecookbook/issues', '/issues'].each do |path|
      get path, params: { set_filter: 1, c: %w[subject description] }
      assert_response :success
      assert_select "tr#issue-#{@issue.id} + tr td.description", text: /Vidclosed description/
    end
  end
end
