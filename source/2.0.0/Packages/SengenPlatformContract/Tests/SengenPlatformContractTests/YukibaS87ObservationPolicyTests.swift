// SPDX-License-Identifier: MulanPSL-2.0
import Testing
@testable import SengenPlatformContract

@Test func s87ObservationOnlyCanNeverBecomeVisibleMidFlight() {
  for product in [false,true] {
    for start in [false,true] {
      let p=YukibaS87ObservationPolicy(productMode:product,visibleAtStart:start)
      #expect(p.observationOnly == (product && !start))
      #expect(p.requiresClientVerification == !(product && !start))
      for now in [false,true] {
        for verified in [false,true] {
          #expect(p.permitsWrite(visibleNow:now,clientVerified:verified)==(product && start && now && verified))
        }
      }
    }
  }
}

@Test func s87ObservationTimingSeparatesHandlerFromQueueAndRetainsDeadline() throws {
  let t=try #require(YukibaS87ObservationPolicy.timing(keyStart:1_000_000,enqueued:8_000_000,started:9_000_000))
  #expect(t.preEnqueue==7)
  #expect(t.queue==1)
  #expect(YukibaS87ObservationPolicy.timing(keyStart:8,enqueued:7,started:9)==nil)
  #expect(YukibaS87ObservationPolicy.timing(keyStart:1,enqueued:9,started:8)==nil)
  #expect(YukibaS87ObservationPolicy.inDeadline(keyStart:100,now:12_000_100))
  #expect(!YukibaS87ObservationPolicy.inDeadline(keyStart:100,now:12_000_101))
  #expect(!YukibaS87ObservationPolicy.inDeadline(keyStart:100,now:99))
}
