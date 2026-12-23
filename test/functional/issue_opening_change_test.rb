# frozen_string_literal: true

require_relative '../test_helper'

# A member who may edit an issue but not open it cannot open it for themselves
# through a change of the tracker or the assignee, whatever page submits it: the
# rule is on Issue, for the user of the request. Automatic changes stay as they
# are. The controller stands for a page of another plugin: it saves the submitted
# attributes as the user or, for an automatic change, as somebody else.
class IssueOpeningChangeTest < ActionController::TestCase
  include RedmineViewIssueDescription::TestHelper

  class EditorController < ApplicationController
    def update
      issue = Issue.find(params[:id])
      author = params[:as] ? User.find(params[:as]) : User.current
      issue.init_journal(author)
      issue.subject = params[:subject] if params[:subject]
      issue.send(:safe_attributes=, params[:issue], author)
      issue.assigned_to_id = params[:rule_assigns] if params[:rule_assigns]
      issue.send(:safe_attributes=, params[:corrected], author) if !issue.save && params[:corrected]
      issue.save
      render plain: issue.errors.full_messages.to_sentence
    end
  end

  tests EditorController

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

  setup do
    @dlopper = User.find_by_login('dlopper')
    role = Role.find_by_name('Developer')
    vid_grant(role, :edit_issues, :view_issue_description)
    role.set_permission_trackers(:view_issue_description, [2])
    role.save!
    @issue = Issue.generate!(project: Project.find('ecookbook'), tracker: Tracker.find(1),
                             author: User.find(1), status_id: 1)
    @request.session[:user_id] = @dlopper.id
  end

  test 'a tracker with which the user may open the issue is refused' do
    editor_update({ tracker_id: 2 })
    assert_equal I18n.t(:error_vid_change_opens_issue, locale: :en), response.body
    assert_equal 1, @issue.reload.tracker_id
  end

  test 'assigning the issue to themselves is refused' do
    editor_update({ assigned_to_id: @dlopper.id })
    assert_equal I18n.t(:error_vid_change_opens_issue, locale: :en), response.body
    assert_nil @issue.reload.assigned_to_id
  end

  test 'a page that sets something itself first is refused as well' do
    editor_update({ tracker_id: 2 }, subject: 'Changed')
    assert_equal I18n.t(:error_vid_change_opens_issue, locale: :en), response.body
    assert_equal 1, @issue.reload.tracker_id
  end

  test 'a change that leaves the issue closed is saved' do
    editor_update({ tracker_id: 3, assigned_to_id: 2, subject: 'Changed' })
    assert_equal '', response.body
    assert_equal [3, 2, 'Changed'], @issue.reload.values_at(:tracker_id, :assigned_to_id, :subject)
  end

  test 'a refused change that is corrected is saved' do
    editor_update({ tracker_id: 2 }, corrected: { tracker_id: 3 })
    assert_equal '', response.body
    assert_equal 3, @issue.reload.tracker_id
  end

  test 'an open issue returns to its own tracker after another error' do
    @issue.update_columns(tracker_id: 2)
    editor_update({ tracker_id: 1, subject: '' }, corrected: { tracker_id: 2, subject: 'Changed' })
    assert_equal '', response.body
    assert_equal [2, 'Changed'], @issue.reload.values_at(:tracker_id, :subject)
  end

  test 'an issue the user may open is changed freely' do
    @issue.update_columns(tracker_id: 2)
    editor_update({ assigned_to_id: @dlopper.id })
    assert_equal @dlopper.id, @issue.reload.assigned_to_id
  end

  test 'an automatic assignment is kept' do
    editor_update({ subject: 'Changed' }, rule_assigns: @dlopper.id)
    assert_equal '', response.body
    assert_equal @dlopper.id, @issue.reload.assigned_to_id
  end

  test 'a change by an automatic user during the request is kept' do
    @request.session[:user_id] = 1
    editor_update({ tracker_id: 2 }, as: @dlopper.id)
    assert_equal '', response.body
    assert_equal 2, @issue.reload.tracker_id
  end

  test 'a change outside a request is kept' do
    issue = Issue.find(@issue.id)
    issue.send(:safe_attributes=, { 'tracker_id' => '2' }, @dlopper)
    assert issue.save, issue.errors.full_messages.to_sentence
    assert_equal 2, @issue.reload.tracker_id
  end

  private

  def editor_update(issue, **params)
    with_routing do |set|
      set.draw { put 'editor/:id', to: 'issue_opening_change_test/editor#update' }
      with_settings(notified_events: []) { put :update, params: { id: @issue.id, issue: issue, **params } }
    end
    assert_response :success
  end
end
