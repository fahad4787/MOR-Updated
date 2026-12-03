  jQuery( function() {
    jQuery( ".sortable_list" ).sortable({
      update: function(e, ui)
      {
        jQuery.ajax({
          url: jQuery(this).data("url"),
          method: "POST",
          beforeSend: function(xhr) {xhr.setRequestHeader('X-CSRF-Token', jQuery('meta[name="csrf-token"]').attr('content'))},
          data: jQuery(this).sortable('serialize')
        });
      }
    });
  });