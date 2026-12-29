# frozen_string_literal: true

require_relative '../test_helper'

# Redmine asks the activity for the last date per project, and gets dates
# instead of issues and journals.
class LastActivityDateTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details

  test 'the projects list shows the last activity date to a user who may not open the issues' do
    issue = Issue.generate!(project_id: 1, tracker_id: 1, author_id: 1)
    issue.update_columns(created_on: Time.utc(2030, 1, 2, 12))
    log_user('dlopper', 'foo')
    get '/projects', params: { display_type: 'list', c: %w[name last_activity_date], set_filter: 1 }
    assert_response :success
    assert_select 'tr#project-1 td.last_activity_date', text: %r{01/02/2030}

    Journal.create!(journalized: issue, user_id: 1, notes: 'note').update_columns(created_on: Time.utc(2030, 1, 3, 12))
    get '/projects', params: { display_type: 'list', c: %w[name last_activity_date], set_filter: 1 }
    assert_select 'tr#project-1 td.last_activity_date', text: %r{01/03/2030}
  end
end
