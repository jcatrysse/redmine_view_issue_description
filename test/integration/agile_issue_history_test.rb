# frozen_string_literal: true

require_relative '../test_helper'

# redmine_agile tells the history of an issue on pages of its own and in its API, and
# lists the issues of a sprint. All of it follows the page of the issue.
if Redmine::Plugin.installed?(:redmine_agile)
  class AgileIssueHistoryTest < Redmine::IntegrationTest
    include RedmineViewIssueDescription::TestHelper

    fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
             :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
             :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

    setup do
      Setting.rest_api_enabled = '1'
      @project = Project.find('ecookbook')
      @project.enabled_module_names |= %w[agile agile_backlog]
      @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
      @role = Role.find_by_name('Developer')
      vid_grant(@role, :view_issues, :view_agile_queries, :view_backlog)
      AgileSprint.delete_all
      @sprint = AgileSprint.create!(project: @project, name: 'Vidsprint', status: AgileSprint::ACTIVE, start_date: Date.current, end_date: Date.current + 7)
      @closed_to_user, @assigned = ['closed to dlopper', 'of dlopper'].map { |name| planned_issue(name) }
      @assigned.update_columns(assigned_to_id: @dlopper.id)
      log_user('dlopper', 'foo')
    end

    def planned_issue(name)
      issue = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1), subject: "Vidhistory #{name}")
      issue.init_journal(User.find(1))
      issue.agile_data.agile_sprint = @sprint
      issue.save!
      issue
    end

    def history_pages(issue)
      ['status', 'status.csv', 'assignee', 'done_ratio'].map { |page| "/issues/#{issue.id}/#{page}" }
    end

    def json(path, params = {})
      get path, params: params, headers: credentials('dlopper', 'foo')
      assert_response :success
      response.parsed_body
    end

    def assert_known_issues(*issues)
      return unless Issue.respond_to?(:agile_openable) # since redmine_agile 2.0

      ids = issues.map(&:id).sort
      timeline = json('/agile/issues_timeline.json', issue_ids: [@closed_to_user.id, @assigned.id])
      assert_equal ids, timeline['issues_timeline']['issues'].pluck('id').sort
      sprint = json("/projects/ecookbook/agile_sprints/#{@sprint.id}.json", include: 'issues')
      assert_equal ids, sprint['agile_sprint']['issues'].pluck('id').sort

      get "/projects/ecookbook/agile_sprints/#{@sprint.id}"
      assert_response :success
      [@closed_to_user, @assigned].each do |issue|
        assert_equal issues.include?(issue), response.body.include?("/issues/#{issue.id}"), issue.subject
        assert_equal issues.include?(issue), response.body.include?(issue.subject), issue.subject
      end
    end

    test 'the history of an issue the user may not open is refused, and its sprint does not name it' do
      get "/issues/#{@closed_to_user.id}"
      assert_response :forbidden
      history_pages(@closed_to_user).each do |page|
        get page
        assert_response :forbidden, page
        assert_not_includes response.body, 'Vidhistory'
      end
      assert_known_issues @assigned
    end

    test 'who may open the issue reads its history' do
      history_pages(@assigned).each do |page|
        get page
        assert_response :success, page
      end
      vid_grant(@role, :view_issue_description)
      history_pages(@closed_to_user).each do |page|
        get page
        assert_response :success, page
      end
      assert_known_issues @assigned, @closed_to_user
    end
  end
end
