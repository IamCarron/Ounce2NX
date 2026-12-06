// The tabs of the settings app and the activity that holds them.
#pragma once

#include <borealis.hpp>

namespace o2n::ui
{
brls::View* makeGameTab(int index);
brls::View* makeConsoleTab();
brls::View* makeAboutTab();
brls::View* makeNoGamesTab();

// The app's one screen: a header, the tabs on the left and the footer.
brls::Activity* mainActivity();
}
