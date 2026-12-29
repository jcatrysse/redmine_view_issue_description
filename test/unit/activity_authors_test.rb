# frozen_string_literal: true

require_relative '../test_helper'

# The events of several people at once (options[:author_ids]) are those of each
# of them, for every user: no issue, description or note more.
class ActivityAuthorsTest < ActiveSupport::TestCase
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details

  NAMES = %w[open assigned private watched elsewhere].freeze
  PERMISSIONS = [
    [],
    [:view_watched_issues],
    [:view_watched_issues, :view_issue_description],
    [:view_private_notes, :view_issue_description]
  ].freeze

  setup do
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    @role.update!(issues_visibility: 'default')
    @role.remove_permission!(:view_private_notes)
    Issue.delete_all
    Journal.delete_all
    JournalDetail.delete_all
    Watcher.delete_all
    # The tests ask for the events of users 1 and 2, not of 3
    [1, 2, 3].each do |author_id|
      NAMES.each { |name| issue_of(author_id, name) }
    end
  end

  def issue_of(author_id, name)
    issue = Issue.generate!(project_id: name == 'elsewhere' ? 5 : 1, tracker_id: 1, author_id: author_id,
                            subject: "#{name} #{author_id}", description: "text of #{name} #{author_id}",
                            is_private: %w[private watched].include?(name), assigned_to: (@dlopper if name == 'assigned'))
    Watcher.insert!({ watchable_type: 'Issue', watchable_id: issue.id, user_id: @dlopper.id }) if name == 'watched'
    [false, true].each do |private_note|
      Journal.create!(journalized: issue, user_id: author_id, notes: "#{private_note ? 'private' : 'public'} note of #{issue.subject}",
                      private_notes: private_note)
    end
    Journal.create!(journalized: issue, user_id: author_id, notes: 'file', details: [JournalDetail.new(property: 'attachment', prop_key: 1, value: 'a.txt')])
    issue
  end

  # What the activity shows of an event
  def shown(model, user, options)
    model.find_events('issues', user, nil, nil, options).map do |event|
      next [event.id, event.subject, event.description] if model == Issue

      [event.id, event.issue.subject, event.notes, event.visible_details(user).size]
    end
  end

  def assert_same_events(user, message)
    [Issue, Journal].product([nil, 1, 4, 100]).each do |model, limit|
      each = [1, 2].flat_map { |id| shown(model, user, author: User.find(id), limit: limit) }.sort.reverse
      together = shown(model, user, author_ids: [1, 2], limit: limit)
      together = together.sort.reverse unless limit
      assert_equal each.first(limit || each.size), together, "#{message}, #{model}, limit #{limit.inspect}"
    end
  end

  test 'a user who may not open the issues gets no text of them' do
    assert_equal({ 'open 1' => nil, 'assigned 1' => 'text of assigned 1', 'open 2' => nil, 'assigned 2' => 'text of assigned 2' },
                 shown(Issue, @dlopper, author_ids: [1, 2], limit: 10).to_h { |_, subject, text| [subject, text] }
                   .except('elsewhere 1', 'elsewhere 2'))
    notes = shown(Journal, @dlopper, author_ids: [1, 2], limit: 100).reject { |row| row[1].start_with?('elsewhere') }
    assert_equal ['assigned 1', 'assigned 2', 'open 1', 'open 2'], notes.map(&:second).uniq.sort
    assert_equal ['file', 'public note of assigned 1', 'public note of assigned 2'], notes.filter_map(&:third).uniq.sort
    assert_equal [0], notes.select { |row| row[1].start_with?('open') }.map(&:last).uniq
  end

  test 'only the events of the people asked for' do
    assert_equal ['open 2', 'private 2', 'assigned 2', 'watched 2', 'elsewhere 2'].sort,
                 shown(Issue, User.find(1), author_ids: [2], limit: 100).map(&:second).sort
    [Issue, Journal].each do |model|
      assert_empty shown(model, User.find(1), author_ids: [], limit: 100)
      assert_equal shown(model, User.find(1), {}).size, shown(model, User.find(1), author_ids: [1, 2, 3]).size
    end
  end

  test 'several people at once give the events of each of them, whatever the user may see' do
    [User.find(1), @dlopper, User.find(2), User.find_by_login('someone'), User.anonymous].each { |user| assert_same_events(user, user.login) }
    %w[own default all].each do |visibility|
      @role.update!(issues_visibility: visibility)
      PERMISSIONS.each do |permissions|
        @role.remove_permission!(:view_watched_issues, :view_issue_description, :view_private_notes)
        vid_grant(@role, *permissions)
        assert_same_events(User.find(@dlopper.id), "#{visibility} #{permissions}")
      end
    end
  end

  test 'asking for several people does not change what the user sees afterwards' do
    vid_grant(@role, :view_watched_issues)
    before = [Issue.visible(@dlopper).ids.sort, Issue.visible_condition(@dlopper)]
    RedmineViewIssueDescription::WatchedClauseCache.clear
    shown(Issue, @dlopper, author_ids: [2], limit: 10)
    shown(Journal, @dlopper, author_ids: [2], limit: 10)

    assert_equal before, [Issue.visible(@dlopper).ids.sort, Issue.visible_condition(@dlopper)]
    assert_includes Issue.visible(@dlopper).pluck(:subject), 'watched 1'
  end
end
