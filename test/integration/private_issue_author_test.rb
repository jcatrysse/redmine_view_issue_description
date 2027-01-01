# frozen_string_literal: true

require_relative '../test_helper'

# Issues visibility "All non private issues" includes the private issues of the
# user: with view_issue_description the author opens them, without it they stay closed.
class PrivateIssueAuthorTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers

  setup do
    @role = Role.generate!(permissions: [:view_issues, :view_issue_description], issues_visibility: 'default')
    project = Project.generate!(is_public: false, enabled_module_names: %w[issue_tracking])
    @author, other = User.find_by_login('jsmith'), User.find_by_login('dlopper')
    [@author, other].each { |user| Member.create!(principal: user, project: project, roles: [@role]) }
    @issue, @foreign = [@author, other].map do |author|
      Issue.generate!(project: project, author: author, is_private: true, description: "Text of #{author.login}")
    end
    log_user('jsmith', 'jsmith')
  end

  test 'the author opens the page and sees the description in the list, not those of others' do
    get "/issues/#{@issue.id}"
    assert_response :success
    assert_select '.description .wiki', text: 'Text of jsmith'
    get "/issues/#{@foreign.id}"
    assert_response :forbidden

    with_settings rest_api_enabled: '1' do
      get '/issues.json', params: { issue_id: "#{@issue.id},#{@foreign.id}" }, headers: credentials('jsmith')
    end
    assert_equal({ @issue.id => 'Text of jsmith' }, response.parsed_body['issues'].to_h { |issue| [issue['id'], issue['description']] })
  end

  test 'without the permission the page is refused to the author too' do
    @role.remove_permission!(:view_issue_description)
    get "/issues/#{@issue.id}"
    assert_response :forbidden
  end
end
