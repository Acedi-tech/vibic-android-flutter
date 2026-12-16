import XCTest
final class Smoke: XCTestCase {
 @MainActor func testVibic() throws {
  continueAfterFailure = false
  let app = XCUIApplication(bundleIdentifier:"com.vibic.vibicFlutterPreview")
  app.activate()
  func item(_ label:String)->XCUIElement {
    app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",label)).firstMatch
  }
  func press(_ label:String){
    let target=item(label)
    XCTAssertTrue(target.waitForExistence(timeout:6))
    target.tap()
  }
  func wait(_ duration:Double){Thread.sleep(forTimeInterval:duration)}
  XCTAssertTrue(item("Alpine Club").waitForExistence(timeout:15))
  press("Alpine Club")
  press("Меню чата")
  press("Поиск в переписке")
  wait(1)
  app.typeText("Alpine")
  XCTAssertTrue(item("Alpine lake 2026").waitForExistence(timeout:8))
  press("Alpine lake 2026")
  wait(1)
  XCTAssertTrue(item("Меню чата").waitForExistence(timeout:5))
  XCTAssertTrue(item("Alpine lake 2026").isHittable)
  print("SEARCH_OK")
  press("Назад")
  wait(1)
  press("Папки чатов")
  press("Создать папку")
  wait(0.8)
  app.textFields.firstMatch.tap()
  app.typeText("QA Folder")
  press("Alpine Club")
  press("Сохранить")
  XCTAssertTrue(item("QA Folder").waitForExistence(timeout:5))
  press("QA Folder")
  press("Удалить папку")
  app.buttons["Удалить"].firstMatch.tap()
  wait(1)
  XCTAssertTrue(item("Создать папку").exists)
  XCTAssertFalse(item("QA Folder").exists)
  print("FOLDER_EDIT_OK")
 }
}
