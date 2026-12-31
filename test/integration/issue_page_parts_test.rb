# frozen_string_literal: true

require_relative '../test_helper'

# Parts of the issue page that core also serves on an address of their own: the
# reactions, the tabs of the history and the related issues. They are refused to
# whoever may not open the issue, and given to everybody else.
class IssuePagePartsTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

  setup do
    Setting.rest_api_enabled = '1'
    @project = Project.find('ecookbook')
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    vid_grant(@role, :view_issues, :view_time_entries, :manage_issue_relations)
    @issue = issue('closed to dlopper')
    @other = issue('closed as well')
    @journal = Journal.create!(journalized: @issue, user: User.find(1), notes: 'Vidpart note')
    log_user('dlopper', 'foo')
  end

  def issue(name)
    Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1), subject: "Vidpart #{name}")
  end

  def relate(from, to)
    IssueRelation.create!(issue_from: from, issue_to: to, relation_type: 'relates')
  end

  def react(object)
    post '/reactions', params: { object_type: object.class.name, object_id: object.id }, xhr: true
  end

  def open_to_dlopper(issue)
    issue.update_columns(assigned_to_id: @dlopper.id)
  end

  if defined?(Reaction)
    test 'a reaction to an issue the user may not open, or to a note of it, is refused' do
      get "/issues/#{@issue.id}"
      assert_response :forbidden
      [@issue, @journal].each do |object|
        Reaction.create!(reactable: object, user: User.find(1))
        assert_no_difference('Reaction.count') { react(object) }
        assert_response :forbidden
        assert_not_includes response.body, 'Redmine Admin'
      end
    end

    test 'taking back a reaction is refused as well' do
      [@issue, @journal].each do |object|
        reaction = Reaction.create!(reactable: object, user: @dlopper)
        assert_no_difference 'Reaction.count' do
          delete "/reactions/#{reaction.id}", params: { object_type: object.class.name, object_id: object.id }, xhr: true
        end
        assert_response :forbidden
      end
    end

    test 'who may open the issue reacts to it and to its notes' do
      { 'grant' => -> { vid_grant(@role, :view_issue_description) },
        'assignee' => -> { open_to_dlopper(@issue) },
        'watcher' => lambda {
          vid_grant(@role, :view_watched_issues)
          Watcher.create!(watchable: @issue, user: @dlopper)
        } }.each do |name, open|
        ActiveRecord::Base.transaction do
          open.call
          [@issue, @journal].each do |object|
            assert_difference('Reaction.count', 1, name) { react(object) }
            assert_response :success, name
            reaction = Reaction.last
            assert_difference('Reaction.count', -1, name) do
              delete "/reactions/#{reaction.id}", params: { object_type: object.class.name, object_id: object.id }, xhr: true
            end
          end
          raise ActiveRecord::Rollback
        end
      end
    end

    test 'a reaction to news stays as core has it' do
      news = News.create!(project: @project, author: User.find(1), title: 'Vidpart news', description: 'News')
      assert_difference('Reaction.count') { react(news) }
      assert_response :success
    end
  end

  test 'the tabs of the history are refused with the page' do
    TimeEntry.generate!(issue: @issue, comments: 'Vidpart hours')
    get "/issues/#{@issue.id}/tab/time_entries", xhr: true
    assert_response :forbidden
    assert_not_includes response.body, 'Vidpart'
    get "/issues/#{@issue.id}/tab/changesets", xhr: true
    assert_response :forbidden

    open_to_dlopper(@issue)
    get "/issues/#{@issue.id}/tab/time_entries", xhr: true
    assert_response :success
    assert_includes response.body, 'Vidpart hours'
  end

  test 'the relations of an issue the user may not open are not listed, added to or removed' do
    relation = relate(@issue, @other)
    auth = credentials('dlopper', 'foo')
    get "/issues/#{@issue.id}/relations.json", headers: auth
    assert_response :forbidden
    get "/relations/#{relation.id}.json", headers: auth
    assert_response :forbidden
    third = issue('third')
    assert_no_difference ['IssueRelation.count', 'Journal.count'] do
      post "/issues/#{@issue.id}/relations", params: { relation: { issue_to_id: third.id } }, xhr: true
      assert_response :forbidden
      post "/issues/#{@issue.id}/relations.json", params: { relation: { issue_to_id: third.id } }, headers: auth
      assert_response :forbidden
      delete "/relations/#{relation.id}", params: { issue_id: @issue.id }, xhr: true
      assert_response :forbidden
      delete "/relations/#{relation.id}.json", headers: auth
      assert_response :forbidden
    end
  end

  test 'a relation stands on the page of both issues: one that opens is enough' do
    relation = relate(@issue, @other)
    open_to_dlopper(@other)
    auth = credentials('dlopper', 'foo')
    get "/issues/#{@other.id}/relations.json", headers: auth
    assert_response :success
    assert_equal [relation.id], response.parsed_body['relations'].pluck('id')
    get "/relations/#{relation.id}.json", headers: auth
    assert_response :success
    assert_difference 'IssueRelation.count', -1 do
      delete "/relations/#{relation.id}", params: { issue_id: @other.id }, xhr: true
    end
    assert_response :success
    assert_difference 'IssueRelation.count' do
      post "/issues/#{@other.id}/relations", params: { relation: { issue_to_id: @issue.id } }, xhr: true
    end
    assert_response :success
  end
end
