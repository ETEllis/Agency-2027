import Foundation
import Testing
@testable import Agency

private func finishedSource() -> Job {
    Job(id:"origin",room:"studio",preset:"director",brief:"Write a weekly recap",status:"done",progress:100,
        model:"apple",owner:"owner",revision:3,budget:3000,home:"node",source:"direct")
}

@Test func onlyOwnedFinishedWorkAtTheCurrentOfficeCanContinue() {
    let job = finishedSource()
    #expect(job.canContinue(owner:true,node:"node",hasConflict:false))
    #expect(!job.canContinue(owner:false,node:"node",hasConflict:false))
    #expect(!job.canContinue(owner:true,node:"other",hasConflict:false))
    #expect(!job.canContinue(owner:true,node:"node",hasConflict:true))
    var guest = job, delegated = job, recursive = job, pending = job, transfer = job
    guest.guestOnly = true
    delegated.transferTo = "peer"
    recursive.source = "schedule/weekly"
    pending.status = "running"
    transfer.transferID = "transfer"
    for blocked in [guest,delegated,recursive,pending,transfer] {
        #expect(!blocked.canContinue(owner:true,node:"node",hasConflict:false))
    }
}

@Test func scheduleKeepsTheOriginalRoomModelAndBudgetAndRequiresExplicitApproval() throws {
    let job = finishedSource()
    var state = OfficeState(jobs:[job])
    var item = WakeSchedule.continuing(job,in:state)
    #expect(item.sourceJob == job.id && item.sourceVersion == job.revision)
    #expect(item.model == job.model && item.room == job.room && item.preset == job.preset && item.budget == job.budget)
    #expect(item.matchesOriginal(in:state))
    #expect(item.trigger == "manual")
    #expect(item.saveAction(approved:false)?.approve == nil)
    item.trigger = "message"
    #expect(item.saveAction(approved:false) == nil)
    let action = try #require(item.saveAction(approved:true))
    #expect(action.approve == true && action.action == "schedule")
    let stored = try JSONDecoder().decode(OfficeAction.self,from:JSONEncoder().encode(action))
    #expect(stored.schedule?.sourceJob == "origin" && stored.schedule?.sourceVersion == 3)
    item.id = "repeat"
    item.brief = "Write a shorter weekly recap"
    item.paused = true
    #expect(item.matchesOriginal(in:state))
    #expect(item.saveAction(approved:false)?.schedule?.paused == true)
    #expect(item.toggleAction(approved:false) == nil)
    #expect(item.toggleAction(approved:true)?.approve == true)
    state.schedules = [item]
    #expect(WakeSchedule.continuing(job,in:state) == item)
    item.paused = false
    #expect(item.toggleAction(approved:false)?.action == "toggleSchedule")
    item.model = "hosted"
    #expect(!item.matchesOriginal(in:state))
    item.model = job.model
    state.jobs[0].revision += 1
    #expect(!item.matchesOriginal(in:state))
}

@Test func completedSinglePersonWorkLeadsWithOneAnswerAndKeepsTheTraceOptional() {
    var job = finishedSource()
    let lead = Agent(id:"lead",name:"Lead")
    let solo = Preset(id:"director",roles:[OfficeRole(id:"director",partners:[lead])])
    let team = Preset(id:"studio",roles:[OfficeRole(id:"group",partners:[lead,Agent(id:"second")])])
    #expect(!job.showsAnswerFirst(team:solo))
    job.result = "The answer."
    #expect(job.showsAnswerFirst(team:nil))
    #expect(job.showsAnswerFirst(team:solo))
    #expect(!job.showsAnswerFirst(team:team))
    job.preset = "solo"
    #expect(job.showsAnswerFirst(team:nil))
    job.preset = "custom"
    #expect(job.showsAnswerFirst(team:solo))
    #expect(!job.showsAnswerFirst(team:team))
    job.status = "running"
    #expect(!job.showsAnswerFirst(team:solo))
}
