defmodule NewYouWeb.FrameSets.Support do
  @moduledoc false
  def frames,
    do: [
      {:signup, "Registration split", "Onboarding", "meadow",
       [
         {:title, "Heading", "h2", "Create your NewYou account"},
         {:body, "Introduction", "header p",
          "Save your favourite routes and pick up where you left off."},
         {:action, "Action", "button", "Create account"},
         {:image, "Photo", "img", "meadow"}
       ]},
      {:signup_card, "Registration card", "Onboarding", "lake",
       [
         {:title, "Heading", "h2", "Create your NewYou account"},
         {:body, "Introduction", "header p",
          "Save your favourite routes and pick up where you left off."},
         {:action, "Action", "button", "Create account"}
       ]},
      {:verification, "Verification pending", "Onboarding", "sunbeams",
       [
         {:title, "Heading", "h2", "Check your email"},
         {:body, "Introduction", "p",
          "Open the link in your inbox to finish setting up your account."},
         {:action, "Action", ".frame-action", "Preview verification"},
         {:other, "Secondary link", "a.ny-link", "Change email"}
       ]},
      {:magic_link, "Magic link confirmation", "Onboarding", "forest",
       [
         {:title, "Heading", "h2", "Your sign-in link"},
         {:body, "Introduction", "p",
          "This example shows the return step after opening a sign-in link."},
         {:action, "Action", ".frame-action", "Continue to Today"},
         {:other, "Secondary link", "a.ny-link", "Back to login"}
       ]},
      {:welcome, "Onboarding welcome", "Onboarding", "forest",
       [
         {:title, "Heading", "h2", "Welcome to NewYou"},
         {:body, "Introduction", "p",
          "Choose a few preferences to help shape your first week. You can change them later."},
         {:action, "Action", ".frame-action", "Plan my week"},
         {:other, "Secondary link", "a.ny-link", "Explore first"}
       ]},
      {:confirmation, "Next steps", "Onboarding", "forest",
       [
         {:title, "Heading", "h2", "Your week is ready"},
         {:body, "Introduction", "p",
          "Your first walk is waiting for you. See the plan or choose a different starting point."},
         {:action, "Action", ".frame-action", "Start my day"},
         {:other, "Secondary link", "a.ny-link", "Review my choices"}
       ]},
      {:not_found, "404 · page not found", "States", "forest",
       [
         {:title, "Heading", "h2", "We lost the trail"},
         {:body, "Introduction", "p",
          "This page may have moved. Find your way back or search the library."},
         {:action, "Action", ".frame-action", "Back home"},
         {:other, "Secondary link", "a.ny-link", "Search"}
       ]},
      {:error_retry, "Error and retry", "States", "forest",
       [
         {:title, "Heading", "h2", "We couldn’t load your plan"},
         {:body, "Introduction", "p",
          "Your last update is still available. Try opening your plan again."},
         {:action, "Action", ".frame-action", "Try again"},
         {:other, "Secondary link", "a.ny-link", "Get help"}
       ]},
      {:maintenance, "Maintenance", "States", "forest",
       [
         {:title, "Heading", "h2", "A quick pause"},
         {:body, "Introduction", "p", "We’re updating NewYou. Please check back shortly."},
         {:action, "Action", ".frame-action", "Return home"},
         {:other, "Secondary link", "a.ny-link", "Get help"}
       ]},
      {:empty_state, "Empty library", "States", "forest",
       [
         {:title, "Heading", "h2", "Nothing saved yet"},
         {:body, "Introduction", "p",
          "Keep the walks, recipes and lessons you want to revisit here."},
         {:action, "Action", ".frame-action", "Browse the library"},
         {:other, "Secondary link", "a.ny-link", "Go to Today"}
       ]},
      {:no_results, "No results", "States", "forest",
       [
         {:title, "Heading", "h2", "No matches this time"},
         {:body, "Introduction", "p",
          "Try a shorter search or remove a filter to see more results."},
         {:action, "Action", ".frame-action", "Try another search"},
         {:other, "Secondary link", "a.ny-link", "Browse all"}
       ]},
      {:assessment, "Visual questionnaire · save and resume", "Onboarding", "hikers",
       [
         {:label, "Eyebrow", "header p", "Your first week"},
         {:title, "Heading", "h2", "Make room for yourself"},
         {:first, "Question 1", "fieldset:nth-of-type(1) legend",
          "What would you like to start with?"},
         {:second, "Question 2", "fieldset:nth-of-type(2) legend", "When works best for you?"},
         {:third, "Question 3", "fieldset:nth-of-type(3) legend", "How much time do you have?"},
         {:image, "Walking", "img", "hikers"},
         {:second_image, "Meals", "label:nth-of-type(2) img", "meadow"},
         {:third_image, "Reflection", "label:nth-of-type(3) img", "reflection"}
       ]},
      {:preferences, "Language and notifications", "Account", "ridge",
       [
         {:title, "Heading", "h2", "Your preferences"},
         {:first, "Group heading", "legend", "Email notifications"},
         {:action, "Action", ".frame-action", "Save preferences"}
       ]},
      {:feedback, "Banner, notification and toast", "States", "sunbeams",
       [
         {:body, "Introduction", ".ny-notice p",
          "The Saturday walk starts at the east gate this week."},
         {:title, "Heading", "h2", "Saturday group walk"},
         {:action, "Action", ".frame-action", "Add reminder"}
       ]},
      {:overlays, "Confirmation, drawer and bottom sheet", "States", "lake",
       [
         {:title, "Heading", "h2", "A morning by the lake"},
         {:body, "Introduction", "p", "Saturday at 08:00 · Forest gate"}
       ]},
      {:loading, "Loading skeletons", "States", "hills",
       [
         {:title, "Heading", "h2", "Loading your walks…"}
       ]},
      {:legal, "Legal and policy page", "Pages & support", "lake",
       [
         {:title, "Heading", "h2", "Terms and privacy"},
         {:body, "Introduction", "#policy-terms p",
          "Read the current terms in the linked document before creating an account."},
         {:second_body, "Privacy", "#policy-privacy p",
          "Open the privacy notice to review how NewYou handles personal information."},
         {:third_body, "Help", "#policy-help p",
          "If you need help finding a document, send the team a message."}
       ]}
    ]
end
