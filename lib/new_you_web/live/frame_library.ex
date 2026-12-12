defmodule NewYouWeb.FrameLibrary do
  @moduledoc """
  Development-only catalogue. Phoenix compiles the same templates the editor
  offers for copying. Only the browser sees edits to the sample values.
  """
  use Phoenix.Component

  import NewYouWeb.Components.Design.Section
  import NewYouWeb.Components.Design.PhotoSections
  import NewYouWeb.Components.Design.Card
  import NewYouWeb.Components.Design.Link
  import NewYouWeb.Components.Design.Icon
  import NewYouWeb.Components.Design.FrameSections

  embed_templates "frames/*.html"

  @photos [
    {"wellness-bowl", "Colourful salad bowl"},
    {"wellness-breakfast", "Breakfast spread with fresh fruit"},
    {"wellness-walk", "Runner on an outdoor path"},
    {"hills", "Clouds lifting over a green mountain pass"},
    {"ridge", "Sunrise over a misty hillside"},
    {"trees", "A footbridge leading into the woods"},
    {"lake", "A cabin on the shore of a mountain lake"},
    {"mountains", "Pine trees beneath a granite cliff"},
    {"forest", "Sunlight falling on a forest path"},
    {"woodland", "Evergreens framing a clear mountain stream"},
    {"pines", "A winding path under misty pines"},
    {"reflection", "Pink mountain peaks reflected in still water"},
    {"sunbeams", "Sunbeams falling across a rocky green ridge"},
    {"boats", "Wooden boats beside a mountain jetty"},
    {"meadow", "A deer grazing below a granite dome"},
    {"hikers", "Two hikers walking towards snowy peaks"},
    {"peak", "Snowy peaks above a valley"},
    {"1494790108377", "Sample portrait 1"},
    {"1500648767791", "Sample portrait 2"},
    {"1531123897727", "Sample portrait 3"},
    {"1506794778202", "Sample portrait 4"},
    {"1534528741775", "Sample portrait 5"},
    {"1507003211169", "Sample portrait 6"},
    {"1499952127939", "Sample portrait 7"},
    {"1504257432389", "Sample portrait 8"},
    {"1507591064344", "Sample portrait 9"},
    {"1508214751196", "Sample portrait 10"},
    {"1517841905240", "Sample portrait 11"},
    {"1519345182560", "Sample portrait 12"},
    {"1520813792240", "Sample portrait 13"},
    {"1521119989659", "Sample portrait 14"},
    {"1521146764736", "Sample portrait 15"},
    {"1524504388940", "Sample portrait 16"},
    {"1526510747491", "Sample portrait 17"},
    {"1527980965255", "Sample portrait 18"},
    {"1531384441138", "Sample portrait 19"},
    {"1531427186611", "Sample portrait 20"},
    {"1534751516642", "Sample portrait 21"},
    {"1535713875002", "Sample portrait 22"},
    {"1539571696357", "Sample portrait 23"},
    {"1544005313", "Sample portrait 24"}
  ]

  @existing [
    {:cover, "Photo hero", "Heroes", "ridge",
     [
       {:title, "Heading", "h2", "A morning outside"},
       {:body, "Introduction", "p",
        "Follow the trail through the woods to the lake. Stop wherever the view catches your eye."},
       {:action, "Link text", "a", "Explore the trail"},
       {:image, "Background", "img", "ridge"}
     ]},
    {:split, "Split hero", "Heroes", "hills",
     [
       {:title, "Heading", "h2", "Take the long way home"},
       {:body, "Introduction", "p", "Start in the woods and choose your route at the lake."},
       {:action, "Link text", "a", "See the stops"},
       {:image, "Photo", "img", "hills"}
     ]},
    {:grid, "Feature cards", "Content", "trees",
     [
       {:title, "Heading", "h2", "Three stops along the way"},
       {:first, "First card", "li:first-child h3", "The footbridge"},
       {:body, "Description", "li:first-child p",
        "Cross the stream and follow the path beneath the trees."},
       {:image, "First photo", "li:first-child img", "trees"},
       {:second, "Second card", "li:nth-child(2) h3", "The lake"},
       {:second_body, "Description", "li:nth-child(2) p", "Stop for a picnic by the water."},
       {:second_image, "Second photo", "li:nth-child(2) img", "lake"},
       {:third, "Third card", "li:last-child h3", "The lookout"},
       {:third_body, "Description", "li:last-child p",
        "Climb the last stretch for a view across the valley."},
       {:third_image, "Third photo", "li:last-child img", "mountains"}
     ]},
    {:slides, "Photo gallery", "Media", "forest",
     [
       {:title, "Heading", "h2", "Along the trail"},
       {:first, "First caption", "li:first-child figcaption", "The woodland path"},
       {:image, "First photo", "li:first-child img", "forest"},
       {:second, "Second caption", "li:nth-child(2) figcaption", "The lakeside stop"},
       {:second_image, "Second photo", "li:nth-child(2) img", "lake"},
       {:third, "Third caption", "li:last-child figcaption", "The valley lookout"},
       {:third_image, "Third photo", "li:last-child img", "peak"}
     ]},
    {:questions, "FAQ", "Content", "lake",
     [
       {:title, "Heading", "h2", "Before you go"},
       {:intro, "Introduction", "p", "A few details for the morning walk."},
       {:first, "First question", "details:first-child summary", "Where do we meet?"},
       {:body, "Answer", "details:first-child .photo-faq__answer",
        "Meet by the map at the forest entrance."},
       {:second, "Second question", "details:nth-child(2) summary", "What should I bring?"},
       {:second_body, "Answer", "details:nth-child(2) .photo-faq__answer",
        "Bring water and a layer for the breeze by the lake."},
       {:third, "Third question", "details:last-child summary", "Can I take the shorter route?"},
       {:third_body, "Answer", "details:last-child .photo-faq__answer",
        "Yes. Follow the lakeside loop back to the entrance."}
     ]},
    {:callout, "Action row", "Actions", "peak",
     [
       {:title, "Heading", "h2", "Plan your walk"},
       {:body, "Introduction", "p", "Find out where to meet and what to pack."},
       {:action, "Link text", "a span", "Read the FAQ"}
     ]},
    {:jakarta_media, "Jakarta Media", "Media", "trees",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Field notes"},
       {:title, "Heading", "h2", "A closer look at the forest"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "Follow the boardwalk into the trees. The smallest sights are often right beside your feet."},
       {:image, "Photo 1", "[data-photo=\"1\"]", "trees"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "forest"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "lake"},
       {:tag, "Feature label", ".jakarta__note .trail-copy__label", "Trail tip"},
       {:first, "Feature heading", "h3", "Look along the water’s edge"},
       {:second_body, "Feature description", ".jakarta__note p:last-child",
        "Wildflowers grow in the sunny gaps between the reeds."},
       {:video, "Video URL", "video", "/images/guide/flower.mp4"}
     ]},
    {:tango, "Tango CTA", "Actions", "lake",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Weekend walks"},
       {:title, "Heading", "h2", "Take the path by the lake"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "Start at the footbridge, follow the shoreline and finish with a view of the mountains."},
       {:action, "Link text", "a span", "Explore the stops"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "lake"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "mountains"}
     ]},
    {:uniform, "Uniform CTA", "Actions", "forest",
     [
       {:label, "Eyebrow", ".trail-copy__label", "The photo journal"},
       {:title, "Heading", "h2", "From first light to the summit"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "See the trail through the changing light, from the first bend in the woods to the last climb."},
       {:action, "Link text", "a span", "View the gallery"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "forest"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "hills"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "peak"}
     ]},
    {:bravo, "Gallery Bravo", "Media", "lake",
     [
       {:image, "Photo 1", "[data-photo=\"1\"]", "lake"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "forest"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "ridge"},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "trees"},
       {:fifth_image, "Photo 5", "[data-photo=\"5\"]", "peak"},
       {:action, "Gallery link", ".bravo__more strong", "See all 7 photos"},
       {:sixth_image, "Photo 6", "[data-photo=\"6\"]", "mountains"},
       {:seventh_image, "Photo 7", "[data-photo=\"7\"]", "hills"}
     ]},
    {:jakarta_testimonials, "Jakarta Testimonials", "Content", "ridge",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Walkers’ stories"},
       {:title, "Heading", "h2", "A morning worth sharing"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "What walkers remember about their first trip around the lake."},
       {:quote, "Quote 1", ".jakarta__story:nth-of-type(1) blockquote",
        "“We reached the lake just as the mist lifted. My daughter still talks about the little cabin on the far bank.”"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name, "Name", ".jakarta__story:nth-of-type(1) strong", "Mia"},
       {:role, "Byline", ".jakarta__story:nth-of-type(1) span", "Family walk"},
       {:rating, "Score", ".jakarta__rating strong", "4.9"},
       {:rating_label, "Score label", ".jakarta__rating span", "Average rating"},
       {:count, "Review count", ".jakarta__rating p", "From 128 reviews"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "ridge"},
       {:second_quote, "Quote 2", ".jakarta__story:nth-of-type(2) blockquote",
        "“I came on my own and had company before the first bend.”"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "1500648767791"},
       {:second_name, "Name", ".jakarta__story:nth-of-type(2) strong", "Ben"},
       {:second_role, "Byline", ".jakarta__story:nth-of-type(2) span", "Saturday group"},
       {:third_quote, "Quote 3", ".jakarta__story:nth-of-type(3) blockquote",
        "“We took the short loop and still had time for a picnic.”"},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "1531123897727"},
       {:third_name, "Name", ".jakarta__story:nth-of-type(3) strong", "Lindi"},
       {:third_role, "Byline", ".jakarta__story:nth-of-type(3) span", "Lakeside walk"}
     ]},
    {:golf, "Golf CTA", "Actions", "1494790108377",
     [
       {:label, "Eyebrow", ".trail-copy__label", "The walking group"},
       {:title, "Heading", "h2", "Meet us at the trailhead"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "Join the Saturday walk. Choose the lakeside loop or head up to the ridge with a few new faces."},
       {:action, "Link text", "a span", "Find the route"},
       {:secondary, "Second link", "a + a", "What to bring"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:quote, "Quote 1", ".golf__people figure:nth-child(1) q", "Loved the view."},
       {:name, "Name", ".golf__people figure:nth-child(1) strong", "Mia"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
       {:second_quote, "Quote 2", ".golf__people figure:nth-child(2) q", "My first hike!"},
       {:second_name, "Name", ".golf__people figure:nth-child(2) strong", "Ben"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "1531123897727"},
       {:third_quote, "Quote 3", ".golf__people figure:nth-child(3) q", "A quiet start."},
       {:third_name, "Name", ".golf__people figure:nth-child(3) strong", "Lindi"},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "1506794778202"},
       {:fourth_quote, "Quote 4", ".golf__people figure:nth-child(4) q", "Great company."},
       {:fourth_name, "Name", ".golf__people figure:nth-child(4) strong", "Finn"},
       {:fifth_image, "Photo 5", "[data-photo=\"5\"]", "1534528741775"},
       {:fifth_quote, "Quote 5", ".golf__people figure:nth-child(5) q", "Back next week."},
       {:fifth_name, "Name", ".golf__people figure:nth-child(5) strong", "Anna"},
       {:sixth_image, "Photo 6", "[data-photo=\"6\"]", "1507003211169"},
       {:sixth_quote, "Quote 6", ".golf__people figure:nth-child(6) q", "Worth the climb."},
       {:sixth_name, "Name", ".golf__people figure:nth-child(6) strong", "Sam"}
     ]},
    {:testimonial_charlie, "Testimonial Charlie", "Content", "hills",
     [
       {:image, "Photo 1", "[data-photo=\"1\"]", "hills"},
       {:title, "Heading", "h2", "The walk that stayed with me"},
       {:body, "Quote", "blockquote",
        "We set off in thick fog. Halfway up, the clouds parted and we could see every turn of the river below us."},
       {:name, "Attribution", "figcaption", "Mia Jacobs"}
     ]},
    {:alpha_email, "Alpha Email", "Actions", "ridge",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Trail letters"},
       {:title, "Heading", "h2", "A new trail every Friday"},
       {:body, "Introduction", ".alpha-email__content > p",
        "A walking route, a printable map and a few things to look for along the way."},
       {:action, "Button text", "button", "Sign me up"},
       {:privacy, "Privacy note", "details p",
        "This example checks the email format in your browser. It does not send or store your address."}
     ]},
    {:alpha_split_email, "Alpha Split Email", "Actions", "lake",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Saturday walks"},
       {:title, "Heading", "h2", "Where are we going next?"},
       {:body, "Introduction", ".alpha-email__content > p",
        "Get the next meeting point, walking distance and a short packing list in your inbox."},
       {:action, "Button text", "button", "Get the route"},
       {:privacy, "Privacy note", "details p",
        "This example checks the email format in your browser. It does not send or store your address."}
     ]},
    {:echo, "Pricing Echo", "Pricing", "peak",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Walking passes"},
       {:title, "Heading", "h2", "Choose your pass"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Compare the routes and planning tools included with each pass."},
       {:plan1_name, "1 · Plan", "article:nth-child(1) h3", "Solo"},
       {:plan1_month, "1 · Monthly price", "article:nth-child(1) .echo-plan__monthly strong",
        "R49"},
       {:plan1_year, "1 · Yearly price", "article:nth-child(1) .echo-plan__yearly strong",
        "R490"},
       {:plan1_action, "1 · Link text", "article:nth-child(1) a", "See the routes"},
       {:plan1_includes, "1 · Benefits heading", "article:nth-child(1) > p", "For one walker"},
       {:plan1_feature1, "1 · Benefit 1", "article:nth-child(1) li:nth-child(1)",
        "Local route library"},
       {:plan1_feature2, "1 · Benefit 2", "article:nth-child(1) li:nth-child(2)",
        "Printable trail maps"},
       {:plan1_feature3, "1 · Benefit 3", "article:nth-child(1) li:nth-child(3)",
        "Weekly walk notes"},
       {:plan2_name, "2 · Plan", "article:nth-child(2) h3", "Explorer"},
       {:plan2_month, "2 · Monthly price", "article:nth-child(2) .echo-plan__monthly strong",
        "R89"},
       {:plan2_year, "2 · Yearly price", "article:nth-child(2) .echo-plan__yearly strong",
        "R890"},
       {:plan2_action, "2 · Link text", "article:nth-child(2) a", "View the trail"},
       {:plan2_includes, "2 · Benefits heading", "article:nth-child(2) > p",
        "Everything in Solo, plus"},
       {:plan2_feature1, "2 · Benefit 1", "article:nth-child(2) li:nth-child(1)", "Offline maps"},
       {:plan2_feature2, "2 · Benefit 2", "article:nth-child(2) li:nth-child(2)",
        "Elevation profiles"},
       {:plan2_feature3, "2 · Benefit 3", "article:nth-child(2) li:nth-child(3)", "Saved routes"},
       {:plan3_badge, "3 · Badge", "article:nth-child(3) .echo-plan__badge", "Popular"},
       {:plan3_name, "3 · Plan", "article:nth-child(3) h3", "Together"},
       {:plan3_month, "3 · Monthly price", "article:nth-child(3) .echo-plan__monthly strong",
        "R129"},
       {:plan3_year, "3 · Yearly price", "article:nth-child(3) .echo-plan__yearly strong",
        "R1290"},
       {:plan3_action, "3 · Link text", "article:nth-child(3) a", "Meet the group"},
       {:plan3_includes, "3 · Benefits heading", "article:nth-child(3) > p",
        "Everything in Explorer, plus"},
       {:plan3_feature1, "3 · Benefit 1", "article:nth-child(3) li:nth-child(1)",
        "Four walker profiles"},
       {:plan3_feature2, "3 · Benefit 2", "article:nth-child(3) li:nth-child(2)",
        "Shared trip calendar"},
       {:plan3_feature3, "3 · Benefit 3", "article:nth-child(3) li:nth-child(3)",
        "Group route planning"},
       {:plan4_name, "4 · Plan", "article:nth-child(4) h3", "Club"},
       {:plan4_month, "4 · Monthly price", "article:nth-child(4) .echo-plan__monthly strong",
        "R249"},
       {:plan4_year, "4 · Yearly price", "article:nth-child(4) .echo-plan__yearly strong",
        "R2490"},
       {:plan4_action, "4 · Link text", "article:nth-child(4) a", "Meet the guide"},
       {:plan4_includes, "4 · Benefits heading", "article:nth-child(4) > p",
        "Everything in Together, plus"},
       {:plan4_feature1, "4 · Benefit 1", "article:nth-child(4) li:nth-child(1)",
        "Up to 20 walkers"},
       {:plan4_feature2, "4 · Benefit 2", "article:nth-child(4) li:nth-child(2)",
        "Club noticeboard"},
       {:plan4_feature3, "4 · Benefit 3", "article:nth-child(4) li:nth-child(3)",
        "Custom route collections"}
     ]},
    {:whiskey, "Content Whiskey", "Content", "1494790108377",
     [
       {:label, "Eyebrow", ".trail-copy__label", "A letter from Mia"},
       {:title, "Heading", "h2", "Before your first walk"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "A few words from the person who will meet you at the gate."},
       {:first, "Greeting", "article > p:first-child", "Dear fellow walker,"},
       {:body, "Opening", "article > p:nth-child(2)",
        "On my first Saturday here, I arrived twenty minutes early. I spent most of that time checking my laces and wondering if I’d be able to keep up."},
       {:second_body, "Middle", "article > p:nth-child(3)",
        "A woman in a yellow coat offered me tea from her flask. We walked together all the way to the lake. She knew which trees the kingfishers liked, so we stopped at every one."},
       {:third_body, "Closing", "article > p:nth-child(4)",
        "If you feel a little nervous, come and find me by the gate. I’ll be the one with the flask."},
       {:signature, "Signature", ".whiskey__signature", "Mia"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name, "Author", "strong", "Mia Jacobs"},
       {:role, "Role", "footer span", "Saturday walk leader"}
     ]},
    {:north, "Image Group North", "Media", "woodland",
     [
       {:image, "Photo 1", "[data-photo=\"1\"]", "trees"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "lake"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "forest"},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "ridge"},
       {:fifth_image, "Photo 5", "[data-photo=\"5\"]", "mountains"},
       {:sixth_image, "Photo 6", "[data-photo=\"6\"]", "hills"},
       {:seventh_image, "Photo 7", "[data-photo=\"7\"]", "woodland"},
       {:eighth_image, "Photo 8", "[data-photo=\"8\"]", "peak"}
     ]},
    {:faq_charlie, "FAQ Charlie", "Content", "forest",
     [
       {:action, "Link text", "a", "Meet your guide"},
       {:label, "Eyebrow", ".trail-copy__label", "Before you set out"},
       {:title, "Heading", "h2", "Walk questions"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Pick the route that suits your group. Here’s what to expect when you arrive."},
       {:question1, "Question 1", "dl > div:nth-child(1) dt", "Can I come on my own?"},
       {:body, "Answer 1", "dl > div:nth-child(1) dd",
        "Yes. Look for the group at the wooden gate. Your guide will introduce everyone before the walk."},
       {:question2, "Question 2", "dl > div:nth-child(2) dt", "Which route should I take?"},
       {:second_body, "Answer 2", "dl > div:nth-child(2) dd",
        "The lakeside loop is mostly flat. For a steeper climb, take the ridge path after the footbridge."},
       {:question3, "Question 3", "dl > div:nth-child(3) dt", "Where does the walk end?"},
       {:third_body, "Answer 3", "dl > div:nth-child(3) dd",
        "Both paths lead back to the gate. There are picnic tables beside the lake if you’d like to stay for lunch."}
     ]},
    {:dallas, "Feature Dallas", "Content", "mountains",
     [
       {:action, "Link text", "a", "See the photos"},
       {:label, "Eyebrow", ".trail-copy__label", "Route guide"},
       {:title, "Heading", "h2", "Three ways to spend a morning"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Pick a trail for a quiet hour or take the long route to the summit."},
       {:stop1, "Feature 1", "li:nth-child(1) h3", "The boardwalk"},
       {:body, "Description 1", "li:nth-child(1) p", "Follow the timber path through the shade."},
       {:image, "Photo 1", "[data-photo=\"1\"]", "trees"},
       {:stop2, "Feature 2", "li:nth-child(2) h3", "The lake loop"},
       {:second_body, "Description 2", "li:nth-child(2) p",
        "Watch for birds along the reed beds."},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "lake"},
       {:stop3, "Feature 3", "li:nth-child(3) h3", "The ridge"},
       {:third_body, "Description 3", "li:nth-child(3) p",
        "Climb above the trees for a view of the valley."},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "peak"}
     ]},
    {:lost_password_bravo, "Lost Password Bravo", "Account", "lake",
     [
       {:brand, "Brand", "header strong", "NewYou"},
       {:body, "Introduction", "header p", "Enter the email you used to join the walking group."},
       {:title, "Heading", "h2", "Lost your password?"},
       {:action, "Button text", "button", "Get reset link"},
       {:image, "Background", "img", "lake"}
     ]},
    {:reset_password_bravo, "Reset Password Bravo", "Account", "ridge",
     [
       {:brand, "Brand", "header strong", "NewYou"},
       {:body, "Introduction", "header p", "Choose a new password for your walking journal."},
       {:title, "Heading", "h2", "Reset your password"},
       {:action, "Button text", "button", "Reset password"},
       {:image, "Background", "img", "ridge"}
     ]},
    {:login_bravo, "Login Bravo", "Account", "pines",
     [
       {:brand, "Brand", "header strong", "NewYou"},
       {:body, "Introduction", "header p",
        "Pick up where you left off with your saved routes and walking notes."},
       {:title, "Heading", "h2", "Welcome back"},
       {:action, "Button text", "button", "Log in"},
       {:image, "Background", "img", "pines"}
     ]},
    {:indigo, "CTA Indigo", "Actions", "1531123897727",
     [
       {:action, "Link text", "a", "Meet the walkers"},
       {:label, "Eyebrow", ".trail-copy__label", "Saturday mornings"},
       {:title, "Heading", "h2", "Find your walking group"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Come along on your own or bring a friend. We meet at the gate and split into groups by pace."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "1531123897727"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "1506794778202"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "1534528741775"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "1507003211169"},
       {:image_7, "Photo 7", "[data-photo=\"7\"]", "1499952127939"},
       {:image_8, "Photo 8", "[data-photo=\"8\"]", "1504257432389"},
       {:image_9, "Photo 9", "[data-photo=\"9\"]", "1507591064344"},
       {:image_10, "Photo 10", "[data-photo=\"10\"]", "1508214751196"},
       {:image_11, "Photo 11", "[data-photo=\"11\"]", "1517841905240"},
       {:image_12, "Photo 12", "[data-photo=\"12\"]", "1519345182560"},
       {:image_13, "Photo 13", "[data-photo=\"13\"]", "1520813792240"},
       {:image_14, "Photo 14", "[data-photo=\"14\"]", "1521119989659"},
       {:image_15, "Photo 15", "[data-photo=\"15\"]", "1521146764736"},
       {:image_16, "Photo 16", "[data-photo=\"16\"]", "1524504388940"},
       {:image_17, "Photo 17", "[data-photo=\"17\"]", "1526510747491"},
       {:image_18, "Photo 18", "[data-photo=\"18\"]", "1527980965255"},
       {:image_19, "Photo 19", "[data-photo=\"19\"]", "1531384441138"},
       {:image_20, "Photo 20", "[data-photo=\"20\"]", "1531427186611"},
       {:image_21, "Photo 21", "[data-photo=\"21\"]", "1534751516642"},
       {:image_22, "Photo 22", "[data-photo=\"22\"]", "1535713875002"},
       {:image_23, "Photo 23", "[data-photo=\"23\"]", "1539571696357"},
       {:image_24, "Photo 24", "[data-photo=\"24\"]", "1544005313"}
     ]},
    {:zulu, "Feature Zulu", "Content", "trees",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Trail notes"},
       {:title, "Heading", "h2", "Make the most of your walk"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "A little planning leaves more time to enjoy the view."},
       {:tag1, "Group label", ".zulu__group:nth-of-type(1) > p", "Before you leave"},
       {:group1, "Group heading", ".zulu__group:nth-of-type(1) h3", "Plan the route"},
       {:title1, "Feature 1", ".zulu__group:nth-of-type(1) li:nth-child(1) h4",
        "Pick a distance"},
       {:text1, "Description 1", ".zulu__group:nth-of-type(1) li:nth-child(1) p",
        "Compare the short loop and the longer ridge path."},
       {:title2, "Feature 2", ".zulu__group:nth-of-type(1) li:nth-child(2) h4",
        "Check the weather"},
       {:text2, "Description 2", ".zulu__group:nth-of-type(1) li:nth-child(2) p",
        "See where to find shade or shelter along the way."},
       {:title3, "Feature 3", ".zulu__group:nth-of-type(1) li:nth-child(3) h4", "Allow time"},
       {:text3, "Description 3", ".zulu__group:nth-of-type(1) li:nth-child(3) p",
        "Leave an extra half hour for a stop by the lake."},
       {:tag2, "Group label", ".zulu__group:nth-of-type(2) > p", "On the trail"},
       {:group2, "Group heading", ".zulu__group:nth-of-type(2) h3", "Find your way"},
       {:title4, "Feature 4", ".zulu__group:nth-of-type(2) li:nth-child(1) h4",
        "Follow the markers"},
       {:text4, "Description 4", ".zulu__group:nth-of-type(2) li:nth-child(1) p",
        "Look for blue posts at each fork in the path."},
       {:title5, "Feature 5", ".zulu__group:nth-of-type(2) li:nth-child(2) h4", "Save a view"},
       {:text5, "Description 5", ".zulu__group:nth-of-type(2) li:nth-child(2) p",
        "Mark a favourite spot to visit in another season."},
       {:title6, "Feature 6", ".zulu__group:nth-of-type(2) li:nth-child(3) h4", "Stay together"},
       {:text6, "Description 6", ".zulu__group:nth-of-type(2) li:nth-child(3) p",
        "Meet the rest of your group at the footbridge."}
     ]},
    {:timeline_bravo, "Timeline Bravo", "Content", "mountains",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Our story"},
       {:title, "Heading", "h2", "How the trail grew"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Follow the route from a short woodland path to a circuit around the lake."},
       {:year1, "Year 1", "li:nth-child(1) strong", "2014"},
       {:title1, "Event 1", "li:nth-child(1) h3", "First steps"},
       {:text1, "Description 1", "li:nth-child(1) p",
        "Six neighbours walk the old logging path."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "pines"},
       {:year2, "Year 2", "li:nth-child(2) strong", "2016"},
       {:title2, "Event 2", "li:nth-child(2) h3", "A new crossing"},
       {:text2, "Description 2", "li:nth-child(2) p", "Volunteers build the first footbridge."},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:year3, "Year 3", "li:nth-child(3) strong", "2018"},
       {:title3, "Event 3", "li:nth-child(3) h3", "By the lake"},
       {:text3, "Description 3", "li:nth-child(3) p", "The shoreline path opens for summer."},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "lake"},
       {:year4, "Year 4", "li:nth-child(4) strong", "2020"},
       {:title4, "Event 4", "li:nth-child(4) h3", "Into the hills"},
       {:text4, "Description 4", "li:nth-child(4) p", "A longer route reaches the ridge."},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "hills"},
       {:year5, "Year 5", "li:nth-child(5) strong", "2022"},
       {:title5, "Event 5", "li:nth-child(5) h3", "A safer descent"},
       {:text5, "Description 5", "li:nth-child(5) p", "Steps replace the steepest scramble."},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "mountains"},
       {:year6, "Year 6", "li:nth-child(6) strong", "2025"},
       {:title6, "Event 6", "li:nth-child(6) h3", "Full circle"},
       {:text6, "Description 6", "li:nth-child(6) p", "The final link joins the two paths."},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "woodland"}
     ]},
    {:article_juliet, "Article Juliet", "Content", "lake",
     [
       {:label, "Eyebrow", ".trail-copy__label", "The journal"},
       {:title, "Heading", "h2", "Notes from the trail"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "lake"},
       {:date1, "Date 1", "article:nth-of-type(1) .juliet-articles__media span", "12 May 2026"},
       {:tag1, "Category 1", "article:nth-of-type(1) p:first-child", "Field notes"},
       {:headline1, "Headline 1", "article:nth-of-type(1) a", "Where the morning mist settles"},
       {:text1, "Summary 1", "article:nth-of-type(1) h3 + p",
        "The lake is quietest before the first group arrives. Here are three places to stop along the shore."},
       {:name1, "Author 1", "article:nth-of-type(1) small", "Mia Jacobs"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:date2, "Date 2", "article:nth-of-type(2) .juliet-articles__media span", "3 April 2026"},
       {:tag2, "Category 2", "article:nth-of-type(2) p:first-child", "People"},
       {:headline2, "Headline 2", "article:nth-of-type(2) a", "A flask of tea at the gate"},
       {:text2, "Summary 2", "article:nth-of-type(2) h3 + p",
        "Our Saturday walk leader remembers her first trip into the woods."},
       {:name2, "Author 2", "article:nth-of-type(2) small", "Ben Adams"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "hills"},
       {:date3, "Date 3", "article:nth-of-type(3) .juliet-articles__media span", "18 March 2026"},
       {:tag3, "Category 3", "article:nth-of-type(3) p:first-child", "Local history"},
       {:headline3, "Headline 3", "article:nth-of-type(3) a", "How we closed the loop"},
       {:text3, "Summary 3", "article:nth-of-type(3) h3 + p",
        "It took eleven years and a new footbridge to connect both sides of the valley."},
       {:name3, "Author 3", "article:nth-of-type(3) small", "Lindi Botha"}
     ]},
    {:image_juliet, "Image Group Juliet", "Media", "woodland",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "ridge"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "forest"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "hills"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "peak"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "trees"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "lake"},
       {:image_7, "Photo 7", "[data-photo=\"7\"]", "pines"},
       {:image_8, "Photo 8", "[data-photo=\"8\"]", "woodland"},
       {:image_9, "Photo 9", "[data-photo=\"9\"]", "mountains"}
     ]},
    {:romeo, "Feature Romeo", "Content", "peak",
     [
       {:action, "Link text", "a", "Compare routes"},
       {:label, "Eyebrow", ".trail-copy__label", "Choose your route"},
       {:title, "Heading", "h2", "Four ways into the wild"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "From a shady forest path to a breezy summit, find a walk that fits your day."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "lake"},
       {:name1, "Card 1", "button:nth-child(1) strong", "The lake"},
       {:text1, "Description 1", "button:nth-child(1) span",
        "Follow the shore past the cabin and the old boat slip."},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "forest"},
       {:name2, "Card 2", "button:nth-child(2) strong", "The woods"},
       {:text2, "Description 2", "button:nth-child(2) span",
        "Take the quiet path beneath the pines."},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "hills"},
       {:name3, "Card 3", "button:nth-child(3) strong", "The ridge"},
       {:text3, "Description 3", "button:nth-child(3) span",
        "Climb through open grassland above the clouds."},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "peak"},
       {:name4, "Card 4", "button:nth-child(4) strong", "The summit"},
       {:text4, "Description 4", "button:nth-child(4) span",
        "Look across the valley from the highest point."}
     ]},
    {:pricing_charlie, "Pricing Charlie", "Pricing", "ridge",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Membership"},
       {:title, "Heading", "h2", "Choose a walking pass"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Compare individual and group access to the trail library."},
       {:plan1_name, "1 · Plan", "article:nth-of-type(1) h3", "Visitor"},
       {:plan1_body, "1 · Summary", "article:nth-of-type(1) h3 + p",
        "Try the local walks before joining a group."},
       {:plan1_month, "1 · Monthly", "article:nth-of-type(1) .charlie-pricing__monthly strong",
        "R0"},
       {:plan1_year, "1 · Yearly", "article:nth-of-type(1) .charlie-pricing__yearly strong",
        "R0"},
       {:plan1_action, "1 · Action", "article:nth-of-type(1) a", "Browse routes"},
       {:plan1_includes, "1 · List heading", "article:nth-of-type(1) h4", "Included"},
       {:plan1_benefit1, "1 · Benefit 1", "article:nth-of-type(1) li:nth-child(1)",
        "Three local walks"},
       {:plan1_benefit2, "1 · Benefit 2", "article:nth-of-type(1) li:nth-child(2)",
        "Printable directions"},
       {:plan1_benefit3, "1 · Benefit 3", "article:nth-of-type(1) li:nth-child(3)",
        "Trail photos"},
       {:plan2_name, "2 · Plan", "article:nth-of-type(2) h3", "Explorer"},
       {:plan2_body, "2 · Summary", "article:nth-of-type(2) h3 + p",
        "Plan longer days in the hills with offline maps."},
       {:plan2_month, "2 · Monthly", "article:nth-of-type(2) .charlie-pricing__monthly strong",
        "R89"},
       {:plan2_year, "2 · Yearly", "article:nth-of-type(2) .charlie-pricing__yearly strong",
        "R890"},
       {:plan2_action, "2 · Action", "article:nth-of-type(2) a", "See the trails"},
       {:plan2_includes, "2 · List heading", "article:nth-of-type(2) h4", "Included"},
       {:plan2_benefit1, "2 · Benefit 1", "article:nth-of-type(2) li:nth-child(1)",
        "Every visitor route"},
       {:plan2_benefit2, "2 · Benefit 2", "article:nth-of-type(2) li:nth-child(2)",
        "Offline maps"},
       {:plan2_benefit3, "2 · Benefit 3", "article:nth-of-type(2) li:nth-child(3)",
        "Saved walks"},
       {:plan2_benefit4, "2 · Benefit 4", "article:nth-of-type(2) li:nth-child(4)",
        "Elevation profiles"},
       {:plan3_name, "3 · Plan", "article:nth-of-type(3) h3", "Group"},
       {:plan3_body, "3 · Summary", "article:nth-of-type(3) h3 + p",
        "Bring friends and plan your weekends together."},
       {:plan3_month, "3 · Monthly", "article:nth-of-type(3) .charlie-pricing__monthly strong",
        "R149"},
       {:plan3_year, "3 · Yearly", "article:nth-of-type(3) .charlie-pricing__yearly strong",
        "R1490"},
       {:plan3_action, "3 · Action", "article:nth-of-type(3) a", "Meet the group"},
       {:plan3_includes, "3 · List heading", "article:nth-of-type(3) h4", "Included"},
       {:plan3_benefit1, "3 · Benefit 1", "article:nth-of-type(3) li:nth-child(1)",
        "All Explorer maps"},
       {:plan3_benefit2, "3 · Benefit 2", "article:nth-of-type(3) li:nth-child(2)",
        "Six walker profiles"},
       {:plan3_benefit3, "3 · Benefit 3", "article:nth-of-type(3) li:nth-child(3)",
        "Shared calendar"},
       {:plan3_benefit4, "3 · Benefit 4", "article:nth-of-type(3) li:nth-child(4)", "Group notes"}
     ]},
    {:image_indigo, "Image Group Indigo", "Media", "meadow",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "hills"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "boats"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "meadow"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "sunbeams"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "woodland"},
       {:image_7, "Photo 7", "[data-photo=\"7\"]", "peak"}
     ]},
    {:hotel, "Content Hotel", "Content", "boats",
     [
       {:label, "Eyebrow", ".trail-copy__label", "The lakeside route"},
       {:title, "Heading", "h2", "A day on the water’s edge"},
       {:action, "Link text", "a", "See the route in photos"},
       {:point1, "Point 1", "dl div:nth-child(1) dt", "Start at the boathouse"},
       {:body, "Description 1", "dl div:nth-child(1) dd",
        "Follow the shore until the last of the wooden jetties disappears behind the trees."},
       {:point2, "Point 2", "dl div:nth-child(2) dt", "Stop in the meadow"},
       {:second_body, "Description 2", "dl div:nth-child(2) dd",
        "Look for deer in the clearing below the tall granite cliffs."},
       {:point3, "Point 3", "dl div:nth-child(3) dt", "Take the forest path home"},
       {:third_body, "Description 3", "dl div:nth-child(3) dd",
        "Turn uphill at the footbridge and follow the blue markers back to the gate."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "lake"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "hills"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "meadow"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "boats"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "trees"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "forest"}
     ]},
    {:feature_uniform, "Feature Uniform", "Content", "hikers",
     [
       {:label, "Eyebrow", ".trail-copy__label", "The walking club"},
       {:title, "Heading", "h2", "Make a day of it"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Find a route, get to know the group and see how the trail got its start."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "sunbeams"},
       {:tag1, "Label 1", "article:nth-of-type(1) .trail-copy__label", "The routes"},
       {:heading1, "Feature 1", "article:nth-of-type(1) h3", "Find your pace"},
       {:body, "Description 1", "article:nth-of-type(1) h3 + p",
        "Follow the flat path along the water or climb through the pines for a view of the valley."},
       {:action1, "Link 1", "article:nth-of-type(1) a", "Compare routes"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "hikers"},
       {:tag2, "Label 2", "article:nth-of-type(2) .trail-copy__label", "The people"},
       {:heading2, "Feature 2", "article:nth-of-type(2) h3", "Meet your fellow walkers"},
       {:second_body, "Description 2", "article:nth-of-type(2) h3 + p",
        "Our Saturday group meets at the trailhead. Look for the red backpack by the wooden gate."},
       {:action2, "Link 2", "article:nth-of-type(2) a", "Meet the group"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "trees"},
       {:tag3, "Label 3", "article:nth-of-type(3) .trail-copy__label", "The trail"},
       {:heading3, "Feature 3", "article:nth-of-type(3) h3", "Cross the old footbridge"},
       {:third_body, "Description 3", "article:nth-of-type(3) h3 + p",
        "The bridge that connects the two banks began as a sketch on the back of a trail map."},
       {:action3, "Link 3", "article:nth-of-type(3) a", "Read the story"}
     ]},
    {:process_delta, "Process Delta", "Content", "woodland",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Route guide"},
       {:title, "Heading", "h2", "From the gate to the lake"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Five landmarks to look for on the way to the boathouse."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "pines"},
       {:step1, "Step 1", "li:nth-child(1) h3", "Start under the pines"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:step2, "Step 2", "li:nth-child(2) h3", "Cross the footbridge"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "woodland"},
       {:step3, "Step 3", "li:nth-child(3) h3", "Follow the stream"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "meadow"},
       {:step4, "Step 4", "li:nth-child(4) h3", "Pass the meadow"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "boats"},
       {:step5, "Step 5", "li:nth-child(5) h3", "Reach the jetty"}
     ]},
    {:foxtrot, "Content Foxtrot", "Content", "reflection",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "reflection"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "hikers"},
       {:label, "Eyebrow", ".trail-copy__label", "An early start"},
       {:title, "Heading", "h2", "Before the first boat leaves"},
       {:body, "Opening", "h2 + p",
        "For a few minutes each morning, the lake holds a perfect reflection of the peaks."},
       {:second_body, "Middle", "h2 + p + p",
        "Take the path through the pines while the valley is still in shade. At the footbridge, turn towards the water."},
       {:third_body, "Closing", "p:last-of-type",
        "Bring a flask and sit on the jetty. You’ll hear the oars before you see the boat."},
       {:action, "Link text", "a", "Follow the route"}
     ]},
    {:image_echo, "Image Group Echo", "Media", "lake",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "boats"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "lake"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "woodland"}
     ]},
    {:timeline_alpha, "Timeline Alpha", "Content", "ridge",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Trail diary"},
       {:title, "Heading", "h2", "A year by the lake"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "A few dates from the first season of our community walking project."},
       {:date1, "Date 1", "li:nth-child(1) p:first-child", "12 February 2025"},
       {:event1, "Event 1", "li:nth-child(1) h3", "Our first Saturday walk"},
       {:body, "Description 1", "li:nth-child(1) p:last-child",
        "Six neighbours met at the gate with a hand-drawn map. By lunchtime we’d traced a path all the way to the old jetty."},
       {:date2, "Date 2", "li:nth-child(2) p:first-child", "9 May 2025"},
       {:event2, "Event 2", "li:nth-child(2) h3", "A bridge over the stream"},
       {:second_body, "Description 2", "li:nth-child(2) p:last-child",
        "Local carpenters laid the last boards across the stream. For the first time, walkers could reach the meadow without getting their feet wet."},
       {:date3, "Date 3", "li:nth-child(3) p:first-child", "18 October 2025"},
       {:event3, "Event 3", "li:nth-child(3) h3", "The two paths meet"},
       {:third_body, "Description 3", "li:nth-child(3) p:last-child",
        "The final stretch of woodland trail opened in spring. We celebrated with a picnic and a walk around the whole lake."}
     ]},
    {:november, "Feature November", "Content", "meadow",
     [
       {:label, "Eyebrow", ".trail-copy__label", "The lake loop"},
       {:title, "Heading", "h2", "What’s along the way"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Six things to look out for between the forest gate and the lake."},
       {:heading1, "Feature 1", ".november__west li:nth-child(1) h3", "Trail markers"},
       {:text1, "Description 1", ".november__west li:nth-child(1) p",
        "Blue posts point the way at every fork."},
       {:heading2, "Feature 2", ".november__west li:nth-child(2) h3", "Sunny clearings"},
       {:text2, "Description 2", ".november__west li:nth-child(2) p",
        "Stop for a rest beneath the old oak."},
       {:heading3, "Feature 3", ".november__west li:nth-child(3) h3", "Photo stops"},
       {:text3, "Description 3", ".november__west li:nth-child(3) p",
        "Catch the reflections at the jetty."},
       {:heading4, "Feature 4", ".november__east li:nth-child(1) h3", "Group walks"},
       {:text4, "Description 4", ".november__east li:nth-child(1) p",
        "Meet the Saturday walkers at the gate."},
       {:heading5, "Feature 5", ".november__east li:nth-child(2) h3", "A short loop"},
       {:text5, "Description 5", ".november__east li:nth-child(2) p",
        "Allow an hour for the lakeside path."},
       {:heading6, "Feature 6", ".november__east li:nth-child(3) h3", "Picnic tables"},
       {:text6, "Description 6", ".november__east li:nth-child(3) p",
        "Find a shady spot beside the water."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "meadow"}
     ]},
    {:footer_juliet, "Footer Juliet", "Footers", "forest",
     [
       {:group1, "Group 1", "nav div:nth-child(1) h3", "Walks"},
       {:link1_1, "Link 1", "nav div:nth-child(1) a:nth-of-type(1)", "Routes"},
       {:link1_2, "Link 2", "nav div:nth-child(1) a:nth-of-type(2)", "Trail stops"},
       {:link1_3, "Link 3", "nav div:nth-child(1) a:nth-of-type(3)", "Photos"},
       {:group2, "Group 2", "nav div:nth-child(2) h3", "Community"},
       {:link2_1, "Link 1", "nav div:nth-child(2) a:nth-of-type(1)", "Our guides"},
       {:link2_2, "Link 2", "nav div:nth-child(2) a:nth-of-type(2)", "Our story"},
       {:link2_3, "Link 3", "nav div:nth-child(2) a:nth-of-type(3)", "Contact"},
       {:group3, "Group 3", "nav div:nth-child(3) h3", "Journal"},
       {:link3_1, "Link 1", "nav div:nth-child(3) a:nth-of-type(1)", "Latest posts"},
       {:link3_2, "Link 2", "nav div:nth-child(3) a:nth-of-type(2)", "Field guide"},
       {:link3_3, "Link 3", "nav div:nth-child(3) a:nth-of-type(3)", "Questions"},
       {:title, "Newsletter title", "section h2", "Friday trail notes"},
       {:action, "Subscribe button", "button", "Sign me up"},
       {:heading, "Navigation heading", ".juliet-footer__links h2",
        "Where would you like to go?"},
       {:cta, "Call to action", ".juliet-footer__invite h2", "Join us on Saturday"},
       {:body, "Description", ".juliet-footer__invite p",
        "Start at the forest gate and follow the group down to the lake. First-time walkers are welcome."},
       {:link, "Action text", ".juliet-footer__invite a", "Meet the group"},
       {:copyright, "Copyright", "small", "© 2026 NewYou"}
     ]},
    {:success_bravo, "Success Page Bravo", "Pages", "forest",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Welcome to the group"},
       {:title, "Heading", "h2", "You’re on the list"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Look for Friday’s letter with a map and our next meeting time. Until then, enjoy a moment on the trail."},
       {:video, "Video URL", "video", "/images/guide/flower.mp4"}
     ]},
    {:blog_bravo, "Blog Post Bravo", "Articles", "reflection",
     [
       {:date, "Date", "header p", "11 October 2026"},
       {:title, "Title", "h2", "The quiet hour before the boats arrive"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "reflection"},
       {:body, "Opening", ".blog-bravo__body > p:first-child",
        "The first time I reached the jetty before sunrise, I thought the boats had been pulled up onto the bank. The water was so still I could see the knots in the wood twice."},
       {:first, "Subheading", ".blog-bravo__body h3", "Take the slow path"},
       {:second_body, "Paragraph", ".blog-bravo__body h3 + p",
        "We usually go straight down from the car park. That morning we took the longer path under the pines. Somewhere beyond the bridge, a kingfisher crossed in front of us."},
       {:quote, "Quote", "blockquote", "We stayed until the first oar broke the reflection."},
       {:third_body, "Closing", ".blog-bravo__body > p:last-child",
        "If you’re planning the same walk, bring a warm layer and give yourself time to stop. The best seat is the last bench on the left."},
       {:related, "Related heading", "footer h3", "More from the journal"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "hikers"},
       {:link1, "First link", "footer a:first-of-type span", "Plan your first lake walk"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "trees"},
       {:link2, "Second link", "footer a:last-of-type span", "A letter from your guide"}
     ]},
    {:profile_golf, "Profile Golf", "People", "1494790108377",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Our guides"},
       {:title, "Heading", "h2", "Meet the Saturday team"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "These are the people who mark the routes, lead the walks and bring the extra tea."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name1, "Name 1", "li:nth-child(1) h3", "Mia Jacobs"},
       {:role1, "Role 1", "li:nth-child(1) p", "Walk leader"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
       {:name2, "Name 2", "li:nth-child(2) h3", "Ben Adams"},
       {:role2, "Role 2", "li:nth-child(2) p", "Route planner"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "1531123897727"},
       {:name3, "Name 3", "li:nth-child(3) h3", "Lindi Botha"},
       {:role3, "Role 3", "li:nth-child(3) p", "Field photographer"}
     ]},
    {:victor, "Hero Victor", "Heroes", "hikers",
     [
       {:point1, "Point 1", "li:nth-child(1) h3", "Pick your pace"},
       {:text1, "Description 1", "li:nth-child(1) p", "A choice of two routes at the bridge."},
       {:point2, "Point 2", "li:nth-child(2) h3", "Walk together"},
       {:text2, "Description 2", "li:nth-child(2) p", "A local guide leads each group."},
       {:point3, "Point 3", "li:nth-child(3) h3", "Bring a picnic"},
       {:text3, "Description 3", "li:nth-child(3) p", "Stay for lunch at the water’s edge."},
       {:title, "Headline", "h2", "Spend Saturday on the trail"},
       {:body, "Introduction", "header p",
        "Join a guided walk through the forest and down to the lake. We leave from the gate at eight."},
       {:action, "Action", "a", "Choose a route"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "hikers"}
     ]},
    {:contact_golf, "Contact Golf", "Contact", "hills",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "hills"},
       {:title, "Title", "h2", "Get in touch"},
       {:place, "Meeting point", ".contact-golf__map strong", "Forest gate"},
       {:heading, "Form title", "h3", "Ask a guide"},
       {:action, "Button text", "button", "Send message"}
     ]},
    {:patel_cards, "Neil Patel Cards", "Articles", "hikers",
     [
       {:badge, "Ribbon", ".journal-card__ribbon", "New"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "hikers"},
       {:category1, "1 · Category", "article:nth-child(1) .journal-card__meta > span",
        "Walking guides"},
       {:minutes1, "1 · Read time",
        "article:nth-child(1) .journal-card__meta small > span:last-child", "5 min"},
       {:headline1, "1 · Title", "article:nth-child(1) h3 a",
        "How to plan your first walk around the lake"},
       {:summary1, "1 · Summary", "article:nth-child(1) .journal-card__copy > p",
        "Choose a route, pack for the weather and find the group at the gate."},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "1494790108377"},
       {:author1, "1 · Author", "article:nth-child(1) footer strong", "Mia Jacobs"},
       {:role1, "1 · Role", "article:nth-child(1) footer p", "Walk leader"},
       {:date1, "1 · Date", "article:nth-child(1) footer small > span:last-child", "12 Oct 2026"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "reflection"},
       {:category2, "2 · Category", "article:nth-child(2) .journal-card__meta > span",
        "Field notes"},
       {:minutes2, "2 · Read time",
        "article:nth-child(2) .journal-card__meta small > span:last-child", "3 min"},
       {:headline2, "2 · Title", "article:nth-child(2) h3 a",
        "The quiet hour before the boats arrive"},
       {:summary2, "2 · Summary", "article:nth-child(2) .journal-card__copy > p",
        "A morning on the jetty, while the lake still holds a perfect reflection."},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "1531123897727"},
       {:author2, "2 · Author", "article:nth-child(2) footer strong", "Lindi Botha"},
       {:role2, "2 · Role", "article:nth-child(2) footer p", "Field photographer"},
       {:date2, "2 · Date", "article:nth-child(2) footer small > span:last-child", "11 Oct 2026"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "trees"},
       {:category3, "3 · Category", "article:nth-child(3) .journal-card__meta > span",
        "Community"},
       {:minutes3, "3 · Read time",
        "article:nth-child(3) .journal-card__meta small > span:last-child", "2 min"},
       {:headline3, "3 · Title", "article:nth-child(3) h3 a",
        "A letter from your Saturday walk leader"},
       {:summary3, "3 · Summary", "article:nth-child(3) .journal-card__copy > p",
        "A pair of muddy boots and a flask of tea helped me find my people."},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "1500648767791"},
       {:author3, "3 · Author", "article:nth-child(3) footer strong", "Ben Adams"},
       {:role3, "3 · Role", "article:nth-child(3) footer p", "Route planner"},
       {:date3, "3 · Date", "article:nth-child(3) footer small > span:last-child", "8 Oct 2026"}
     ]},
    {:patel_article, "Neil Patel Blog Post", "Articles", "lake",
     [
       {:title, "Article title", "h2", "How to plan your first walk around the lake"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name, "Author", ".field-guide__byline strong", "Mia Jacobs"},
       {:role, "Byline", ".field-guide__byline p", "Saturday walk leader"},
       {:date, "Date", ".field-guide__byline small:first-child", "12 October 2026"},
       {:duration, "Reading time", ".field-guide__byline small:last-child", "5 min read"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "hikers"},
       {:chapter1, "Section 1", "#lake-essentials h3", "The essentials"},
       {:paragraph1, "Paragraph 1", "#lake-essentials p",
        "Meet at the wooden gate at eight. Bring a bottle of water, shoes you’ve already walked in and a layer for the wind. If you’re coming alone, introduce yourself to the guide in the red backpack."},
       {:chapter2, "Section 2", "#lake-route h3", "Which route should you choose?"},
       {:paragraph2, "Paragraph 2", "#lake-route p",
        "The lakeside loop follows a flat path to the jetty. The ridge route starts at the same gate but turns uphill after the bridge. Both groups meet for lunch at the picnic tables by the old boathouse."},
       {:chapter3, "Section 3", "#lake-packing h3", "What to put in your bag"},
       {:paragraph3, "Paragraph 3", "#lake-packing p",
        "Leave a little room at the top for a jacket. When the sun reaches the clearing you’ll want to take it off. A small towel comes in handy if the benches are still wet from the night before."},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "lake"},
       {:chapter4, "Section 4", "#lake-meeting h3", "Finding the meeting point"},
       {:paragraph4, "Paragraph 4", "#lake-meeting p",
        "From the car park, walk past the stone wall and look for a wooden gate with a blue marker. You’ll see a map board just beyond it. The group waits there until everyone has picked a route."},
       {:chapter5, "Section 5", "#lake-pace h3", "Walking at your own pace"},
       {:paragraph5, "Paragraph 5", "#lake-pace p",
        "On the first stretch we walk together. At the fork, the guide pauses to explain both paths. You can decide then whether to follow the water or take the climb."},
       {:chapter6, "Section 6", "#lake-picnic h3", "Where to stop for lunch"},
       {:paragraph6, "Paragraph 6", "#lake-picnic p",
        "The picnic tables sit just above the jetty. If you’d prefer a quieter spot, walk a few minutes farther along the shore to the patch of grass under the trees."},
       {:chapter7, "Section 7", "#lake-return h3", "Getting back to the gate"},
       {:paragraph7, "Paragraph 7", "#lake-return p",
        "The blue markers lead from the boathouse to the stream. Cross the footbridge and turn left. From there, the path winds through the pines and brings you back to the map board."},
       {:cta1, "First CTA title", ".field-guide__actions section:first-child h3",
        "Walk with a guide"},
       {:pitch1, "First CTA body", ".field-guide__actions section:first-child p",
        "Meet the team and find a walking group that suits your pace."},
       {:link1, "First action", ".field-guide__actions section:first-child a", "Meet the guides"},
       {:cta2, "Second CTA title", ".field-guide__actions section:last-child h3",
        "Save the route"},
       {:pitch2, "Second CTA body", ".field-guide__actions section:last-child p",
        "See the five landmarks between the gate and the jetty."},
       {:link2, "Second action", ".field-guide__actions section:last-child a", "View the steps"}
     ]}
  ]

  alias NewYouWeb.FrameSets

  @frames @existing ++
            FrameSets.Navigation.frames() ++
            FrameSets.Discovery.frames() ++
            FrameSets.Programmes.frames() ++
            FrameSets.Events.frames() ++
            FrameSets.Participant.frames() ++
            FrameSets.Wellness.frames() ++
            FrameSets.Commerce.frames() ++ FrameSets.Support.frames()
  @pages [
    {:home, "Homepage", "Pages", "hikers",
     ~w(announcement header_alpha victor romeo programme_cards partner_strip november testimonial_carousel patel_cards questions alpha_email expanded_footer)a},
    {:programme_page, "Programme", "Pages", "sunbeams",
     ~w(header_alpha programme_hero sticky_subnav programme_overview curriculum programme_schedule expert_intro ratings_reviews programme_comparison questions minimal_footer enrolment_bar)a},
    {:editorial_page, "Journal article", "Pages", "lake",
     ~w(header_charlie breadcrumbs patel_article related_content alpha_email expanded_footer)a},
    {:today, "Today", "Pages", "meadow",
     ~w(header_delta participant_welcome plan_today continue_learning weekly_overview recommendations event_list progress mobile_dock)a},
    {:explore_page, "Explore", "Pages", "ridge",
     ~w(header_charlie search_results resources content_carousel expanded_footer)a},
    {:events_page, "Events", "Pages", "pines",
     ~w(header_alpha event_cards event_list event_detail speaker_carousel event_experience expanded_footer)a},
    {:checkout_page, "Checkout", "Pages", "peak", ~w(header_alpha checkout minimal_footer)a},
    {:wellness_page, "Wellness", "Pages", "wellness-bowl",
     ~w(header_delta daily_checkin meal_plan recipes workout guided_player mobile_dock)a},
    {:account_page, "My account", "Pages", "forest",
     ~w(header_delta account_overview preferences purchases subscription_management mobile_dock)a},
    {:journal_page, "Journal index", "Pages", "boats",
     ~w(header_charlie magazine archive alpha_split_email expanded_footer)a},
    {:progress_page, "My progress", "Pages", "trees",
     ~w(header_delta programme_progress habits journal progress mobile_dock)a},
    {:community_page, "Our community", "Pages", "woodland",
     ~w(header_alpha trust_stats member_story video_testimonials profile_golf contact_golf expanded_footer)a}
  ]
  @page_sections Map.new(@pages, fn {id, _, _, _, parts} -> {id, parts} end)
  @edges ~w(cover callout uniform testimonial_charlie alpha_email alpha_split_email north login_bravo reset_password_bravo lost_password_bravo success_bravo indigo image_juliet image_indigo hotel foxtrot footer_juliet contact_golf header_alpha header_bravo header_charlie header_delta announcement mobile_dock breadcrumbs sticky_subnav minimal_footer expanded_footer enrolment_bar)a

  @numbered_images Map.new(1..24, fn i -> {:"image_#{i}", :"alt_#{i}"} end)
  @image_fields Map.merge(@numbered_images, %{
                  image: :alt,
                  second_image: :second_alt,
                  third_image: :third_alt,
                  fourth_image: :fourth_alt,
                  fifth_image: :fifth_alt,
                  sixth_image: :sixth_alt,
                  seventh_image: :seventh_alt,
                  eighth_image: :eighth_alt
                })
  @long_fields [
    :intro,
    :body,
    :second_body,
    :third_body,
    :privacy,
    :paragraph1,
    :paragraph2,
    :paragraph3,
    :paragraph4,
    :paragraph5,
    :paragraph6,
    :paragraph7
  ]

  @sources Map.new(@frames, fn {id, _, _, _, _} ->
             path = Path.join(__DIR__, "frames/#{id}.html.heex")
             {id, File.read!(path)}
           end)

  def library(assigns) do
    assigns =
      assign(assigns,
        frames: @frames,
        catalog: @pages ++ @frames,
        photos: @photos,
        sources: @sources,
        images: @image_fields,
        long_fields: @long_fields
      )

    ~H"""
    <main
      id="design-system"
      class="ds-guide frames"
      data-live-socket="/dev/design-system/live"
      data-live-url="/dev/frames"
      phx-hook="FrameLibrary"
    >
      <header class="frames__mast">
        <h1><strong>NewYou</strong> Frame library</h1>
        <small>{length(@catalog) - length(@frames)} pages · {length(@frames)} layouts</small>
        <a href="/dev/design-system">Design system
        <.design_icon name="hero-arrow-up-right" size="sm" /></a>
      </header>
      <div class="frames__body">
        <aside class="frames__catalog">
          <input type="search" placeholder="Search layouts" aria-label="Search layouts" />
          <select aria-label="Category" data-category-filter>
            <option value="">All categories</option>
            <option :for={category <- Enum.uniq(Enum.map(@catalog, &elem(&1, 2)))}>{category}</option>
          </select>
          <nav aria-label="Layouts">
            <button
              :for={{id, name, category, thumb, _} <- @catalog}
              type="button"
              data-frame={id}
              data-category={category}
              aria-pressed={to_string(id == :home)}
            >
              <img src={"/images/guide/#{thumb}.jpg"} alt="" />
              <span><span data-label>{name}</span><small>{category}</small></span>
            </button>
          </nav>
          <p data-empty hidden role="status">No matching layouts. Try another search or category.</p>
        </aside>
        <div class="frames__workspace">
          <div class="frames__toolbar">
            <h2 data-name>Homepage</h2>
            <div class="frames__sizes" role="group" aria-label="Preview width">
              <button
                :for={
                  {label, icon, width} <- [
                    {"Phone", "hero-device-phone-mobile", "phone"},
                    {"Tablet", "hero-device-tablet", "tablet"},
                    {"Desktop", "hero-computer-desktop", "desktop"}
                  ]
                }
                title={label}
                aria-label={label}
                aria-pressed={to_string(width == "desktop")}
                data-width={width}
              >
                <.design_icon name={icon} />
              </button>
            </div>
            <button
              data-dark
              aria-pressed="false"
              aria-label="Dark background"
              title="Dark background"
            ><.design_icon name="hero-moon" /></button>
            <button class="frames__copy" data-copy><.design_icon
              name="hero-clipboard-document"
              size="sm"
            /> Copy HEEx</button>
          </div>
          <div class="frames__stage" data-size="desktop">
            <iframe title="Layout preview" allowfullscreen src="/dev/frames/preview"></iframe>
          </div>
          <div class="frames__subbar">
            <a
              href="/dev/frames/preview#home"
              class="ny-link"
              target="_blank"
              rel="noopener"
              data-open
            >Open full preview</a>
            <span data-dimensions></span><span role="status" data-status></span>
          </div>
          <div class="frames__tools">
            <h3>Edit example</h3>
            <select data-part aria-label="Section to edit" hidden></select>
            <button data-reset>Reset</button>
          </div>
          <div :for={{id, _, _, _, fields} <- @frames} data-editor={id} hidden={id != :cover}>
            <p :if={id in [:jakarta_testimonials, :golf, :testimonial_charlie]} class="frames__note">
              Stock portraits illustrate fictional quotes and ratings. Replace them before publishing.
            </p>
            <p :if={id in [:alpha_email, :alpha_split_email]} class="frames__note">
              Preview only. Connect a signup handler and replace the privacy note before publishing.
            </p>
            <p :if={id in [:echo, :pricing_charlie]} class="frames__note">
              Sample prices only. Replace the example links with plan destinations.
            </p>
            <p
              :if={id in [:contact_golf, :footer_juliet, :success_bravo, :profile_golf]}
              class="frames__note"
            >
              Sample links and forms. Replace social destinations and connect submission handlers before publishing.
            </p>
            <p :if={fields == []}>Customise the links in the HEEx below.</p>
            <div class="frames__fields">
              <label :for={{key, label, selector, value} <- fields}>
                {label}
                <select
                  :if={Map.has_key?(@images, key)}
                  name={key}
                  data-target={selector}
                >
                  <option
                    :for={{photo, alt} <- @photos}
                    value={"/images/guide/#{photo}.jpg"}
                    data-alt={alt}
                    selected={photo == value}
                  >
                    {alt}
                  </option>
                </select>
                <textarea :if={key in @long_fields} name={key} data-target={selector} rows="3">{value}</textarea>
                <input
                  :if={!Map.has_key?(@images, key) and key not in @long_fields}
                  name={key}
                  data-target={selector}
                  value={value}
                />
              </label>
            </div>
            <pre hidden data-template>{@sources[id]}</pre>
          </div>
          <details class="frames__source">
            <summary>HEEx source</summary>
            <p>
              Import Section, PhotoSections, Card, Link, FrameSections and Icon from NewYouWeb.Components.Design in the calling module.
            </p>
            <pre><code></code></pre>
          </details>
          <p class="frames__note">
            Edits stay in this tab. Replace the example IDs and link targets when you reuse a layout.
          </p>
        </div>
      </div>
    </main>
    """
  end

  def preview(assigns) do
    assigns =
      assign(assigns, frames: @frames, edges: @edges, pages: Jason.encode!(@page_sections))

    ~H"""
    <main
      id="design-system"
      class="ds-guide frame-preview"
      phx-hook="FramePreview"
      data-pages={@pages}
      data-live-socket="/dev/design-system/live"
      data-live-url="/dev/frames/preview"
    >
      <div
        :for={{id, _, _, _, fields} <- @frames}
        id={"frame-#{id}"}
        class={["ny-section", id in @edges && "ny-section--edge"]}
        data-example={id}
        hidden
      >
        {apply(__MODULE__, id, [example_values(fields)])}
      </div>
    </main>
    """
  end

  defp example_values(fields) do
    Enum.reduce(fields, %{}, fn {key, _, _, value}, values ->
      case Map.fetch(@image_fields, key) do
        {:ok, alt_key} ->
          {_, alt} = List.keyfind(@photos, value, 0)
          values |> Map.put(key, "/images/guide/#{value}.jpg") |> Map.put(alt_key, alt)

        :error ->
          Map.put(values, key, value)
      end
    end)
  end
end
