// Old MOR pages set up field watchers (Form.Element.Observer / EventObserver) for search boxes
// that are not always on the page (for example the user search box on pages a customer opens).
// Prototype then fails with "Cannot read properties of null (reading 'tagName')" and stops the
// rest of the page script. Skip a watcher whose field is not on the page.
(function () {
  if (typeof Form === 'undefined' || !Form.Element) { return; }
  [Form.Element.Observer, Form.Element.EventObserver].forEach(function (klass) {
    if (!klass) { return; }
    var init = klass.prototype.initialize;
    klass.prototype.initialize = function (element) {
      if (!$(element)) { return; }
      return init.apply(this, arguments);
    };
  });
})();
