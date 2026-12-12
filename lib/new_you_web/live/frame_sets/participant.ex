defmodule NewYouWeb.FrameSets.Participant do
  @moduledoc false
  def frames,
    do: [
      {:participant_welcome, "Welcome back", "Participant", "hills",
       [
         {:title, "Heading", "h2", "Welcome back"},
         {:body, "Introduction", "p", "A little movement can make room for a better day."}
       ]},
      {:plan_today, "Your plan for today", "Participant", "hills",
       [
         {:title, "Heading", "h2", "Your plan for today"},
         {:body, "Introduction", ".participant__heading p", "Small steps, made for your day."}
       ]},
      {:continue_learning, "Pick up where you left off", "Participant", "forest",
       [
         {:title, "Heading", "h2", "Pick up where you left off"},
         {:body, "Introduction", ".participant__heading p",
          "Your next lesson is ready whenever you are."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "forest"}
       ]},
      {:programme_progress, "Your programme journey", "Participant", "hills",
       [
         {:title, "Heading", "h2", "Your programme journey"},
         {:body, "Introduction", ".participant__heading p",
          "A little progress adds up over time."}
       ]},
      {:weekly_overview, "Your week at a glance", "Participant", "hills",
       [
         {:title, "Heading", "h2", "Your week at a glance"},
         {:body, "Introduction", ".participant__heading p",
          "Make space for the things that help you feel good."}
       ]},
      {:habits, "Little habits, lasting rhythm", "Participant", "hills",
       [
         {:title, "Heading", "h2", "Little habits, lasting rhythm"},
         {:body, "Introduction", ".participant__heading p",
          "Tick off the habits you have made time for this week."}
       ]},
      {:journal, "A moment for yourself", "Participant", "hills",
       [
         {:title, "Heading", "h2", "A moment for yourself"},
         {:body, "Introduction", "p",
          "What felt good today? Write as much or as little as you like."}
       ]},
      {:progress, "Look how far you have come", "Participant", "hills",
       [
         {:title, "Heading", "h2", "Look how far you have come"},
         {:body, "Introduction", ".participant__heading p",
          "Every step counts, including the small ones."}
       ]},
      {:recommendations, "A little inspiration for you", "Participant", "hills",
       [
         {:title, "Heading", "h2", "A little inspiration for you"},
         {:body, "Introduction", ".participant__heading p", "Ideas for your next small step."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "hills"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "meadow"},
         {:image_3, "Photo 3", "[data-photo=\"3\"]", "hikers"}
       ]},
      {:saved, "Saved for later", "Participant", "forest",
       [
         {:title, "Heading", "h2", "Saved for later"},
         {:body, "Introduction", ".participant__heading p",
          "Your favourite ideas, all in one place."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "forest"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "meadow"}
       ]},
      {:account_overview, "Your account", "Participant", "hills",
       [
         {:title, "Heading", "h2", "Your account"},
         {:body, "Introduction", ".participant__heading p",
          "Your details and preferences, in one place."}
       ]}
    ]
end
