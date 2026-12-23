# frozen_string_literal: true

require_relative '../test_helper'

# The rule of test/functional/issue_opening_change_test.rb on the pages around it:
# inline edit follows it, a mail reply and a subtask that goes along with its
# parent stay as core has them (decision of 2026-12-23).
class IssueOpeningChangePagesTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

  setup do
    @project = Project.find('ecookbook')
    @dlopper = User.find_by_login('dlopper')
    @role = Role.find_by_name('Developer')
    vid_grant(@role, :edit_issues, :add_issue_notes, :view_issue_description)
    @role.set_permission_trackers(:view_issue_description, [2])
    @role.save!
    @issue = closed_issue
    log_user('dlopper', 'foo')
  end

  test 'a mail reply keeps its keywords' do
    with_settings mail_handler_api_enabled: '1', mail_handler_api_key: 'secret' do
      post '/mail_handler', params: { key: 'secret', allow_override: 'all', email: <<~MAIL }
        From: dlopper@somenet.foo
        To: redmine@somenet.foo
        Subject: [eCookbook - Bug ##{@issue.id}] Reply
        Content-Type: text/plain

        Tracker: Feature request

        Text of the reply
      MAIL
    end
    assert_response :created
    assert_equal 2, @issue.reload.tracker_id
    assert_equal 'Text of the reply', @issue.journals.last.notes.strip
  end

  test 'a subtask goes along with its parent to another project' do
    @role.add_permission!(:manage_subtasks)
    target = Project.find(2)
    Member.where(project_id: target.id, user_id: @dlopper.id).destroy_all
    role = Role.generate!(permissions: [:view_issues, :add_issues, :edit_issues, :view_issue_description])
    Member.create!(principal: @dlopper, project: target, roles: [role])
    parent = Issue.generate!(project: @project, tracker: Tracker.find(1), assigned_to: @dlopper)
    child = closed_issue(parent_issue_id: parent.id)

    put "/issues/#{parent.id}", params: { issue: { project_id: target.id } }
    assert_redirected_to "/issues/#{parent.id}"
    assert_equal [target.id, target.id], [parent.reload.project_id, child.reload.project_id]
  end

  if Redmine::Plugin.installed?(:redmine_inline_edit_issues)
    test 'inline edit refuses the change and saves the other issues' do
      @role.add_permission!(:issues_inline_edit)
      other = closed_issue
      put '/inline_issues/update_multiple', params: { issues: {
        @issue.id.to_s => { tracker_id: '2' }, other.id.to_s => { subject: 'Changed' }
      } }
      assert_response :redirect
      assert_include I18n.t(:error_vid_change_opens_issue, locale: :en), flash[:error].to_s
      assert_equal [1, 'Changed'], [@issue.reload.tracker_id, other.reload.subject]

      get "/issues/#{@issue.id}"
      assert_response :forbidden
    end
  end

  private

  def closed_issue(**attributes)
    Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1), status_id: 1, **attributes)
  end
end
