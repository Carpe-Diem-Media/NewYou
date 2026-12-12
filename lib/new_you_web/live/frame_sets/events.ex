defmodule NewYouWeb.FrameSets.Events do
  @moduledoc false

  def frames do
    [
      {:partner_strip, "Community partners", "Trust", "hills",
       [
         {:title, "Heading", "h2", "Together on the path"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Illustrative partners supporting our walking community."}
       ]},
      {:trust_stats, "Community in numbers", "Trust", "meadow",
       [
         {:title, "Heading", "h2", "Small steps, shared"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Illustrative numbers from our sample walking community."}
       ]},
      {:testimonial_carousel, "Portrait testimonials", "Trust", "1494790108377",
       [
         {:title, "Heading", "h2", "A little more room to breathe"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Fictional stories from our sample community."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"}
       ]},
      {:video_testimonials, "Video testimonials", "Trust", "forest",
       [
         {:title, "Heading", "h2", "Stories in motion"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Illustrative video previews. The local sample video is a placeholder."}
       ]},
      {:member_story, "Member story", "Trust", "1494790108377",
       [
         {:title, "Heading", "h2", "Meet Mia"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "A fictional member story about finding a walking routine."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"}
       ]},
      {:ratings_reviews, "Ratings and reviews", "Trust", "meadow",
       [
         {:title, "Heading", "h2", "What walkers say"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Illustrative ratings and reviews for the sample programme."}
       ]},
      {:event_cards, "Event cards", "Community", "hikers",
       [
         {:title, "Heading", "h2", "Make a date with the outdoors"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Sample gatherings for walkers of all experience levels."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "hikers"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "forest"},
         {:image_3, "Photo 3", "[data-photo=\"3\"]", "hills"}
       ]},
      {:event_list, "Dated event list", "Community", "hills",
       [
         {:title, "Heading", "h2", "Upcoming gatherings"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "These dates and events are illustrative."}
       ]},
      {:event_detail, "Event detail and signup", "Community", "hikers",
       [
         {:title, "Heading", "h2", "Make walking a habit"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Join an illustrative webinar about making time for movement."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "hikers"}
       ]},
      {:speaker_carousel, "Speaker carousel", "Community", "1500648767791",
       [
         {:title, "Heading", "h2", "Meet the hosts"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "The people in this sample are fictional."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
         {:image_3, "Photo 3", "[data-photo=\"3\"]", "1531123897727"}
       ]},
      {:event_experience, "Live and replay event", "Community", "forest",
       [
         {:title, "Heading", "h2", "Watch together, or later"},
         {:body, "Introduction", ".ny-heading > p:last-child",
          "Explore this illustrative event experience."}
       ]}
    ]
  end
end
