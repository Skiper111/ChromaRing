import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class ChromaRingApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        return [new ChromaRingView()];
    }

    function onSettingsChanged() as Void {
        WatchUi.requestUpdate();
    }
}
