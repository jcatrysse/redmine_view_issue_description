# frozen_string_literal: true

require_relative '../test_helper'

# The issues a user watches are read once per request: a watcher who is removed
# sees nothing of the issue in the next one, whichever way they watched it.
class WatcherRemovedTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations

  setup do
    Setting.rest_api_enabled = '1'
    @watcher = User.find_by_login('dlopper')
    project = Project.generate!(is_public: false)
    role = Role.generate!(permissions: [:view_issues, :view_watched_issues], issues_visibility: 'own')
    Member.create!(principal: @watcher, project: project, roles: [role])
    @issue = Issue.generate!(project: project, author: User.find(1), is_private: true,
                             subject: 'Vidwatched', description: 'Vidsecret')
  end

  def pages(login = 'dlopper', password = 'foo')
    headers = credentials(login, password)
    get "/issues/#{@issue.id}.json", headers: headers
    status = response.status
    lists = ['/issues.json?set_filter=1&status_id=*&subject=Vidwatched', '/search.json?q=Vidsecret&issues=1'].map do |path|
      get path, headers: headers
      assert_response :success
      response.body.include?('Vidwatched')
    end
    [status, *lists]
  end

  test 'a removed watcher sees nothing more' do
    Watcher.create!(watchable: @issue, user: @watcher)
    assert_equal [200, true, true], pages

    delete "/issues/#{@issue.id}/watchers/#{@watcher.id}.json", headers: credentials('admin', 'admin')
    assert_response :no_content
    assert_equal [403, false, false], pages
    assert_equal [200, true, true], pages('admin', 'admin')
  end

  test 'nor does a user who leaves the group that watches' do
    group = Group.generate!
    group.users << @watcher
    Watcher.create!(watchable: @issue, user: group)
    assert_equal [200, true, true], pages

    delete "/groups/#{group.id}/users/#{@watcher.id}.json", headers: credentials('admin', 'admin')
    assert_response :no_content
    assert_equal [403, false, false], pages
  end
end
